<?php

namespace App\Http\Controllers\Buyer;

use App\Actions\AwardProjectAction;
use App\Actions\RejectOfferAction;
use App\Http\Controllers\Controller;
use App\Http\Requests\Buyer\Offer\AwardOfferRequest;
use App\Http\Requests\Buyer\Offer\RejectOfferRequest;
use App\Models\Offer;

/**
 * Public copy: a sample of the real controller — two of its actions.
 * Each one has the same shape: a FormRequest that authorises through the
 * Policy, one Action that does the work, a redirect.
 */
class OfferController extends Controller
{
    /**
     * CODE-006: inject the actions via the container so test doubles and
     * services with their own dependencies resolve cleanly.
     */
    public function __construct(
        private readonly AwardProjectAction $awardProject,
        private readonly RejectOfferAction $rejectOfferAction,
    ) {}

    public function rejectOffer(RejectOfferRequest $request, Offer $offer)
    {
        // OfferPolicy::reject + rule in RejectOfferRequest; the transactional
        // workflow (offer flip + thread + message + audit + mail) lives in
        // RejectOfferAction.
        $this->rejectOfferAction->execute(
            $offer,
            $request->user(),
            $request->input('rejection_reason'),
        );

        return redirect()
            ->route('buyer.projects.offers', $offer->project)
            ->with('status', 'offer-rejected');
    }

    public function awardOffer(AwardOfferRequest $request, Offer $offer)
    {
        // OfferPolicy::award + rules in AwardOfferRequest. The award is the
        // offer as sent; AwardProjectAction snapshots its figures.
        try {
            $this->awardProject->execute(
                project:      $offer->project,
                winningOffer: $offer,
                message:      $request->input('message'),
                actor:        $request->user(),
            );
        } catch (\DomainException $e) {
            // CODE-043: lost a race under the row lock — a colleague awarded
            // or cancelled the RFQ, or the offer left Submitted, between the
            // policy check and the lock. Nothing was written.
            return redirect()->route('buyer.projects.offers', $offer->project)
                ->withErrors(['award' => $e->getMessage()]);
        }

        return redirect()
            ->route('buyer.projects.award', $offer->project)
            ->with('status', 'contract-awarded');
    }
}
