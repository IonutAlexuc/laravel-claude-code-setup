<?php

namespace App\Actions;

use App\Enums\OfferType;
use App\Enums\OfferStatus;
use App\Mail\NotifyExternalOfferRejected;
use App\Mail\NotifySupplierOfferRejected;
use App\Models\Offer;
use App\Models\User;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Mail;

/**
 * ARCH (A1): the "reject an offer" workflow used to live inline in
 * Buyer\OfferController::rejectOffer — offer flip + thread firstOrCreate +
 * system message + audit + supplier/external mail branch, all unwrapped. Its
 * siblings (requestRevision → RequestRevisionAction, awardOffer →
 * AwardProjectAction) already delegate; this brings reject in line.
 *
 * Side effects:
 *   - Offer -> Rejected (+ buyer_rejection_reason)
 *   - the offer seller's thread (MessageService::openThread)
 *   - One 'offer_rejected' system Message
 *   - activity_log('offer.rejected')
 *   - Queues NotifySupplierOfferRejected (registered) or
 *     NotifyExternalOfferRejected (token invitee) AFTER commit
 *
 * Authorisation is the caller's responsibility (OfferPolicy::reject via the
 * FormRequest).
 */
class RejectOfferAction
{
    public function execute(Offer $offer, User $actor, ?string $rejectionReason): void
    {
        $project = $offer->project;

        // Cross-aggregate writes (offer + thread + message + audit) wrapped so a
        // mid-workflow failure can't leave a Rejected offer with no message /
        // audit trail. Mail is queued after the commit (two-phase).
        DB::transaction(function () use ($offer, $project, $actor, $rejectionReason) {
            // SEC-037: status is not mass-assignable.
            $offer->forceFill([
                'status'                 => OfferStatus::Rejected,
                'buyer_rejection_reason' => $rejectionReason,
            ])->save();

            // The notice goes into the offer's SELLER's thread. An offer with no seller (external, still on an
            // email invitee) has no registered thread — as before, its
            // channel is the email below.
            if ($offer->supplierProfile !== null) {
                $messages = app(\App\Services\MessageService::class);
                $messages->openThread($project, $offer->supplierProfile);
                $messages->writeSellerMessage($project, $offer->supplierProfile, [
                    'sender_user_id' => $actor->id,
                    'body'           => $rejectionReason ?? '',
                    'type'           => 'offer_rejected',
                ]);
            }

            activity_log('offer.rejected', $offer, $actor, [
                'offer_id'              => $offer->id,
                'rfq_number'            => $project->project_code,
                'supplier_company'      => $offer->supplierCompany ? ($offer->supplierCompany->display_name) : null,
                'supplier_country_code' => strtoupper($offer->supplierCompany?->country?->iso2 ?? ''),
                'rejection_reason'      => $rejectionReason,
            ] + $offer->sellerAuditKeys());
        });

        if ($offer->type === OfferType::External && $offer->invitee?->email) {
            Mail::to($offer->invitee->email)
                ->queue(new NotifyExternalOfferRejected($offer->invitee, $offer, $project, $actor));
        } else {
            // CODE-039: the owner, else the company's active managers.
            foreach ($offer->supplierRecipients() as $supplierUser) {
                Mail::to($supplierUser->notificationEmail())
                    ->queue(new NotifySupplierOfferRejected($supplierUser, $offer, $project, $actor));
            }
        }
    }
}
