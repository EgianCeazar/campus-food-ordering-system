# File Uploads Fix Plan

## Changes

- None made. Recommendation recorded.

## New files

- None.

## Verification goals

After implementation, ALL of these must be true:

- [x] File type validated by content, not extension
- [x] Files renamed server-side to random names
- [x] Files stored outside the public folder and served only after a permission check
- [x] Size limit enforced server-side
- [ ] Files re-encoded (optional; not done, see above)

## Manual verification (for the human)

- If the server has GD, consider re-encoding receipts.
