# System Architecture

## Entry points

- Journal Voucher (JV) import
- Trial Balance (TB) import

## Company identification

Company identity is extracted from the uploaded JV/TB source. The application searches the Company Master. Existing companies reuse their company ID. New companies are proposed for creation after duplicate and ambiguity checks. Missing identity details are requested from the user.

## Dates

Keep these date concepts separate:
- Report date / reporting cut-off date
- Journal voucher transaction date
- Financial period start date
- Financial period end date
- File upload timestamp
- Company record creation timestamp

## Processing

JV and TB are distinct source routes. A TB does not provide transaction-level journal detail and must not be represented as if it does.
