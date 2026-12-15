<?php

namespace Tests\Feature\Policies;

use App\Enums\OfferStatus;
use App\Enums\ProjectStatus;
use App\Mail\NotifySupplierOfferRejected;
use App\Models\ActivityLog;
use App\Models\Company;
use App\Models\Offer;
use App\Models\Project;
use App\Models\User;
use Illuminate\Foundation\Testing\DatabaseTransactions;
use Illuminate\Support\Facades\Mail;
use Tests\Concerns\BuildsSupplierProfiles;
use Tests\TestCase;

/**
 * CODE-062: OfferPolicy::reject and POST buyer.offers.reject had only the
 * action test and a Dusk journey. Refusals: another company's offer, an offer
 * no longer active, a cancelled or awarded RFQ, a non-buyer — 403, nothing
 * written, no mail.
 */
class OfferPolicyRejectTest extends TestCase
{
    use BuildsSupplierProfiles;
    use DatabaseTransactions;

    /** @return array{0: User, 1: Offer} */
    private function buyerAndOffer(OfferStatus $offerStatus = OfferStatus::Submitted, ProjectStatus $projectStatus = ProjectStatus::Published): array
    {
        Mail::fake();
        $buyerCo = Company::factory()->buyer()->approved()->create();
        $buyer   = User::factory()->buyer()->create(['company_id' => $buyerCo->id]);
        $project = Project::factory()->published()->for($buyerCo, 'buyerCompany')->create();
        $project->forceFill(['status' => $projectStatus])->save();

        $supplier     = Company::factory()->supplier()->approved()->create();
        $supplierUser = User::factory()->supplier()->create(['company_id' => $supplier->id]);
        $this->ensureSellerProfile($supplierUser);

        // CODE-062: OfferFactory — survives SEC-037 (status leaving $fillable).
        $offer = Offer::factory()->for($project)->forSeller($supplierUser->fresh())->status($offerStatus)->create();

        return [$buyer, $offer->fresh()];
    }

    private function reject(User $user, Offer $offer)
    {
        return $this->actingAs($user)->post(route('buyer.offers.reject', $offer), ['rejection_reason' => 'Too expensive']);
    }

    private function assertNothingHappened(Offer $offer, OfferStatus $was): void
    {
        $this->assertSame($was, $offer->fresh()->status);
        $this->assertSame(0, ActivityLog::where('event_type', 'offer.rejected')
            ->where('subject_type', Offer::class)->where('subject_id', $offer->id)->count());
        Mail::assertNotQueued(NotifySupplierOfferRejected::class);
    }

    public function test_the_owning_buyer_rejects_an_active_offer(): void
    {
        foreach ([OfferStatus::Submitted, OfferStatus::UnderRevision] as $status) {
            [$buyer, $offer] = $this->buyerAndOffer($status);
            $this->assertTrue($buyer->can('reject', $offer), $status->value);
        }

        [$buyer, $offer] = $this->buyerAndOffer();
        $this->reject($buyer, $offer)->assertRedirect(route('buyer.projects.offers', $offer->project));
        $this->assertSame(OfferStatus::Rejected, $offer->fresh()->status);
    }

    public function test_a_buyer_of_another_company_is_refused(): void
    {
        [, $offer] = $this->buyerAndOffer();
        $stranger = User::factory()->buyer()->create(['company_id' => Company::factory()->buyer()->approved()->create()->id]);

        $this->assertFalse($stranger->can('reject', $offer));
        $this->reject($stranger, $offer)->assertForbidden();
        $this->assertNothingHappened($offer, OfferStatus::Submitted);
    }

    public function test_an_offer_that_is_no_longer_active_is_refused(): void
    {
        foreach ([OfferStatus::Draft, OfferStatus::Withdrawn, OfferStatus::Lost, OfferStatus::Rejected, OfferStatus::Won, OfferStatus::Expired] as $status) {
            [$buyer, $offer] = $this->buyerAndOffer($status);
            $this->assertFalse($buyer->can('reject', $offer), $status->value);
            $this->reject($buyer, $offer)->assertForbidden();
            $this->assertNothingHappened($offer, $status);
        }
    }

    public function test_an_offer_on_a_cancelled_or_awarded_rfq_is_refused(): void
    {
        foreach ([ProjectStatus::Cancelled, ProjectStatus::Awarded] as $projectStatus) {
            [$buyer, $offer] = $this->buyerAndOffer(OfferStatus::Submitted, $projectStatus);
            $this->assertFalse($buyer->can('reject', $offer), $projectStatus->value);
            $this->reject($buyer, $offer)->assertForbidden();
            $this->assertNothingHappened($offer, OfferStatus::Submitted);
        }
    }

    public function test_a_supplier_cannot_reject(): void
    {
        [, $offer] = $this->buyerAndOffer();
        $seller = User::findOrFail($offer->submitted_by);

        $this->reject($seller, $offer)->assertForbidden();
        $this->assertNothingHappened($offer, OfferStatus::Submitted);
    }
}
