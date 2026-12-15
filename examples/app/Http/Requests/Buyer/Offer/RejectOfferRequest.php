<?php

namespace App\Http\Requests\Buyer\Offer;

use Illuminate\Foundation\Http\FormRequest;

/**
 * ARCH-007: covers Buyer\OfferController::rejectOffer.
 */
class RejectOfferRequest extends FormRequest
{
    public function authorize(): bool
    {
        return $this->user()->can('reject', $this->route('offer'));
    }

    public function rules(): array
    {
        return [
            'rejection_reason' => 'nullable|string|max:2000',
        ];
    }
}
