<?php

namespace Tests\Feature\Actions;

use App\Actions\RejectOfferAction;
use App\Enums\OfferStatus;
use App\Mail\NotifyExternalOfferRejected;
use App\Mail\NotifySupplierOfferRejected;
use App\Models\ActivityLog;
use App\Models\Company;
use App\Models\Offer;
use App\Models\Project;
use App\Models\RfqInvitee;
use App\Models\User;
use Illuminate\Foundation\Testing\DatabaseTransactions;
use Illuminate\Support\Facades\Mail;
use Tests\Concerns\BuildsSupplierProfiles;
use Tests\TestCase;

/**
 * ARCH (A1): coverage for the RejectOfferAction extracted from
 * Buyer\OfferController::rejectOffer — offer flip + thread + system message +
 * audit + mail, now transactional.
 */
class RejectOfferActionTest extends TestCase
{
    use BuildsSupplierProfiles;
    use DatabaseTransactions;

    public function test_reject_registered_offer_flips_status_messages_audits_and_mails(): void
    {
        Mail::fake();
        $buyerCo  = Company::factory()->buyer()->approved()->create();
        $buyerUser = User::factory()->buyer()->create(['company_id' => $buyerCo->id]);
        $supplierCo = Company::factory()->supplier()->approved()->create();
        $supplierUser = User::factory()->supplier()->create(['company_id' => $supplierCo->id]);
        $this->ensureSellerProfile($supplierUser);
        $project = Project::factory()->published()->for($buyerCo, 'buyerCompany')->create();

        $offer = Offer::forceCreate([
            'project_id'          => $project->id,
            'type'                => 'registered',
            'source'              => 'platform',
            'supplier_company_id' => $supplierCo->id,
            'submitted_by'        => $supplierUser->id,
            'status'              => OfferStatus::Submitted,
            'currency'            => 'EUR',
            'quantity_offered'    => 1,
            'unit'                => 'pcs',
            'unit_price'          => 100,
            'total_price'         => 100,
            'fully_compliant'     => true,
        ]);

        app(RejectOfferAction::class)->execute($offer, $buyerUser, 'Price too high');

        $this->assertSame(OfferStatus::Rejected, $offer->fresh()->status);
        $this->assertSame('Price too high', $offer->fresh()->buyer_rejection_reason);
        $this->assertDatabaseHas('messages', [
            'project_id' => $project->id,
            'type'       => 'offer_rejected',
            'body'       => 'Price too high',
        ]);
        $this->assertDatabaseHas('message_threads', [
            'project_id'          => $project->id,
            'supplier_company_id' => $supplierCo->id,
        ]);
        $this->assertTrue(ActivityLog::where('event_type', 'offer.rejected')
            ->where('subject_id', $offer->id)->exists());
        Mail::assertQueued(NotifySupplierOfferRejected::class, 1);
        Mail::assertNotQueued(NotifyExternalOfferRejected::class);
    }

    public function test_reject_external_offer_mails_the_invitee(): void
    {
        Mail::fake();
        $buyerCo  = Company::factory()->buyer()->approved()->create();
        $buyerUser = User::factory()->buyer()->create(['company_id' => $buyerCo->id]);
        $project = Project::factory()->published()->for($buyerCo, 'buyerCompany')->create();

        $invitee = RfqInvitee::create([
            'project_id' => $project->id,
            'email'      => 'ext@example.com',
            'invited_at' => now(),
            'status'     => 'submitted',
        ]);
        $offer = Offer::forceCreate([
            'project_id'       => $project->id,
            'type'             => 'external',
            'source'           => 'platform',
            'invitee_id'       => $invitee->id,
            'status'           => OfferStatus::Submitted,
            'currency'         => 'EUR',
            'quantity_offered' => 1,
            'unit'             => 'pcs',
            'unit_price'       => 100,
            'total_price'      => 100,
            'fully_compliant'  => true,
        ]);

        app(RejectOfferAction::class)->execute($offer, $buyerUser, null);

        $this->assertSame(OfferStatus::Rejected, $offer->fresh()->status);
        Mail::assertQueued(NotifyExternalOfferRejected::class, 1);
        Mail::assertNotQueued(NotifySupplierOfferRejected::class);
    }
}
