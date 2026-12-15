<?php

namespace App\Policies;

use App\Enums\CompanyStatus;
use App\Enums\OfferStatus;
use App\Enums\ProjectStatus;
use App\Enums\UserRole;
use App\Models\Offer;
use App\Models\User;

/**
 * Public copy: a sample of the real policy — five of its abilities.
 *
 * Two flavours: ownedBy() answers only "is this MY offer?" (IDOR); the
 * others are state-aware and encode the full business rule. A FormRequest's
 * authorize() delegates here — controllers never re-implement a rule inline.
 */
class OfferPolicy
{
    /**
     * ARCH-006: pure ownership check, no status / approved gate.
     *
     * Three supplier-side controllers each carried their own private
     *   abort_unless($offer->supplier_company_id === auth()->user()->company_id, 403);
     * helper. ownedBy() is the narrow IDOR-only check that replaces the
     * duplicates; status / deadline / company-status checks live in the
     * state-aware abilities below.
     */
    public function ownedBy(User $user, Offer $offer): bool
    {
        // MY offer is the one on MY seller profile — a colleague's offer on
        // the same RFQ is not mine to open or change, even within one company.
        return $offer->supplier_company_id === $user->company_id
            && $offer->isOwnedBySeller($user);
    }

    /**
     * Supplier can edit their own offer when:
     * - Offer is the seller's own (ownedBy)
     * - Offer status is Draft or UnderRevision (editable)
     * - Project offer deadline has not passed
     * - The RFQ still takes offers
     * - Supplier company is still Approved
     */
    public function update(User $user, Offer $offer): bool
    {
        if (! $this->ownedBy($user, $offer)) {
            return false;
        }

        if (! $offer->status->isEditable()) {
            return false;
        }

        if ($offer->project->offer_deadline && now()->gt($offer->project->offer_deadline)) {
            return false;
        }

        // An RFQ awarded or cancelled before its deadline takes no more offers.
        if (! in_array($offer->project->status, ProjectStatus::biddableSet(), true)) {
            return false;
        }

        return $user->company?->status === CompanyStatus::Approved;
    }

    /**
     * Supplier can withdraw their own active offer until the RFQ ends:
     * - Offer is the seller's own (ownedBy)
     * - Offer status is active (Submitted / UnderRevision)
     * - Project is not terminal (awarded, cancelled, expired, archived)
     */
    public function withdraw(User $user, Offer $offer): bool
    {
        if (! $this->ownedBy($user, $offer)) {
            return false;
        }

        if (! in_array($offer->status, OfferStatus::activeSet(), true)) {
            return false;
        }

        return in_array($offer->project->status, ProjectStatus::activeSet(), true);
    }

    /**
     * Buyer can reject a submitted or under-revision offer when:
     * - Buyer owns the project
     * - Offer is in Submitted or UnderRevision status
     * - Project is not Cancelled or Awarded
     */
    public function reject(User $user, Offer $offer): bool
    {
        abort_unless($user->role === UserRole::Buyer, 403);

        if (! $offer->project->isOwnedByBuyer($user)) {
            return false;
        }

        if (! in_array($offer->status, OfferStatus::activeSet(), true)) {
            return false;
        }

        // CODE-062: a cancelled or awarded RFQ is final — nothing on it is
        // rejected any more. This keeps a stray active row from being
        // rejected, with its mail, after the award.
        if (in_array($offer->project->status, [ProjectStatus::Cancelled, ProjectStatus::Awarded], true)) {
            return false;
        }

        return true;
    }

    /**
     * Buyer can award a submitted offer when:
     * - Buyer owns the project
     * - Offer status is Submitted (not expired, under_revision, withdrawn, etc.)
     * - The offer is still within its validity date
     * - Project is published and not yet decided (activeSet — CODE-075)
     */
    public function award(User $user, Offer $offer): bool
    {
        abort_unless($user->role === UserRole::Buyer, 403);

        if (! $offer->project->isOwnedByBuyer($user)) {
            return false;
        }

        if ($offer->status !== OfferStatus::Submitted) {
            return false;
        }

        // An offer past its validity date is no longer a binding price.
        if ($offer->validityHasPassed()) {
            return false;
        }

        // CODE-075: only on a published, undecided RFQ (activeSet). The old
        // terminalSet() refusal let a Draft through — a crafted POST could
        // award an RFQ that was never published.
        return in_array($offer->project->status, ProjectStatus::activeSet(), true);
    }
}
