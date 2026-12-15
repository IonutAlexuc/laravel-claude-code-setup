<?php

/**
 * ARCH-020: buyer role routes — split out of the monolithic
 * routes/web.php. Loaded from routes/web.php via require.
 *
 * Public copy: a sample of the real file. It keeps the group wrapper and a
 * few routes that show the rules; most routes are left out.
 */

use App\Http\Controllers\Buyer;
use Illuminate\Support\Facades\Route;

// Buyer routes — the full middleware → prefix → name → group wrapper on entry.
Route::middleware(['auth', 'verified', 'role:buyer'])->prefix('buyer')->name('buyer.')->group(function () {
    Route::get('/dashboard', Buyer\DashboardController::class)->name('dashboard');

    // Everything below requires an approved company
    Route::middleware(\App\Http\Middleware\RequireApprovedCompany::class)->group(function () {

        // RFQ Projects
        Route::get('/projects', [Buyer\ProjectController::class, 'index'])->name('projects.index');
        Route::post('/projects', [Buyer\ProjectWizardController::class, 'store'])->name('projects.store');
        Route::get('/projects/{project}', [Buyer\ProjectController::class, 'show'])->name('projects.show');

        // Wizard: the step segment is constrained here; the FormRequest
        // branches on $this->route('step') (ARCH-007).
        Route::get('/projects/{project}/edit/{step?}', [Buyer\ProjectWizardController::class, 'edit'])->name('projects.edit')->where('step', '[1-6]');
        Route::patch('/projects/{project}/step/{step}', [Buyer\ProjectWizardController::class, 'updateStep'])->name('projects.step.update')->where('step', '[1-6]');

        // Custom actions: POST /<resource>/{x}/<action>, never GET.
        Route::post('/projects/{project}/publish', [Buyer\ProjectWizardController::class, 'publish'])->name('projects.publish');
        Route::post('/projects/{project}/cancel', [Buyer\ProjectLifecycleController::class, 'cancel'])->name('projects.cancel');

        // SEC-003: constrain {collection} at the route level so an attacker
        // cannot probe arbitrary media-library collections (e.g. `nda`).
        Route::post('/projects/{project}/media/{collection}', [Buyer\ProjectMediaController::class, 'upload'])
            ->where('collection', 'drawings_2d|drawings_3d|photos|documents')
            ->name('projects.media.upload');

        // SEC-021: throttle the external invite — the response is uniform, but
        // a high-volume prober could still infer existence from response
        // timing on the email lookup. Rate-limiting + uniform response
        // together close the channel.
        Route::post('/projects/{project}/invite-external', [Buyer\ProjectInviteeController::class, 'inviteExternal'])
            ->middleware('throttle:email-lookup')
            ->name('projects.invite-external');

        // Offer actions — the reject route is the one the rest of examples/ follows.
        Route::post('/offers/{offer}/request-revision', [Buyer\OfferController::class, 'requestRevision'])->name('offers.request-revision');
        Route::post('/offers/{offer}/reject', [Buyer\OfferController::class, 'rejectOffer'])->name('offers.reject');
        Route::post('/offers/{offer}/award', [Buyer\OfferController::class, 'awardOffer'])->name('offers.award');
    });
});
