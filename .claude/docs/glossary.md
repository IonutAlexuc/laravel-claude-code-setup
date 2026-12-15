# Domain glossary (sample)

Part of `CLAUDE.md` § "Domain glossary" — imported there with `@.claude/docs/glossary.md`, so it
loads in every session and carries the same weight as the file itself.

A fresh contributor (human or AI) opening this repo cold spends
real time disambiguating these acronyms. Keep this list short and
update it when a new term lands.

| Term                          | Meaning                                                                                       |
|-------------------------------|-----------------------------------------------------------------------------------------------|
| **RFQ**                       | Request for Quote. The platform's reason for being. A "project" IS an RFQ — same model.       |
| **Project**                   | DB model + UI term for an RFQ. `App\Models\Project`. `project_code` like `RFQ-2026-0042`.     |
| **Offer**                     | A supplier's response to a Project. `App\Models\Offer`. Has price + lead time + terms.        |
| **Buyer / Supplier / Manager / Admin** | Roles (`UserRole`). Buyer and supplier are also company **capabilities**: one company, and one login, can be on both sides of the market — same-company guards keep it from ever meeting itself (matching, offers, invites, threads). |
| **NDA**                       | Non-Disclosure Agreement. Some Projects require suppliers to accept an NDA before bidding. Signed **per seller**: a colleague's signature opens nothing for another seller. |
| **Invitee** (`RfqInvitee`)    | An external (anonymous) supplier invited to bid via email + token. NOT a registered User.    |
| **Offer types** (column: `offers.type`) | `registered` = from a logged-in supplier. `external` = from an invitee. `manual` = entered by the buyer for an external supplier who replied off-platform. |
| **MOQ**                       | Minimum Order Quantity. **NOT a separate field** — implicitly captured via `offers.quantity_offered`. Do NOT add MOQ as a separate column. |
| **Incoterms**                 | Standard international delivery terms (EXW / FOB / CIF / DDP …). Lookup table.                |
| **Offer deadline**            | Last day suppliers can submit an offer. After this the project status flips to `bidding_closed`. |
| **Award**                     | The act of picking a winning offer. `AwardProjectAction::execute`. The award is **the offer as sent**; different terms go through Request Revision first. |
| **Sealed bid phase**          | The window when suppliers bid blind — **no supplier can see another supplier's offer**. The owning buyer does see offers as they arrive. |

*…and 15 more terms in the private repo.*

### Pre-award vs post-award

The most important state distinction in the codebase:

- **Pre-award** = no offer has `OfferStatus::Won`. Contact privacy
  applies. Suppliers cannot see other suppliers' offers — that
  guarantee lives on the supplier branch of `OfferPolicy::view`.
- **Post-award** = the winning offer is `Won`, the project is
  `Awarded`, and full contact details + final pricing become
  visible to the two awarded parties only.

Many bugs we closed (SEC-001, SEC-002, SEC-016) were "X leaked
post-award data pre-award" or "X enforced post-award gates
pre-award". When adding a new visibility rule, decide explicitly
which side of this line it lives on.
