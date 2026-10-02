# Deletion fans out to each Asset's Owner

Immich refuses to delete Assets the authenticated user does not own — an admin API
key cannot do it either. Because this tool exists to clear shared Albums that
several people contributed to, holding **one API key per Account** is not a
convenience feature but the only mechanism that works: Execute groups Discards by
`ownerId` and sends each group with that Owner's key.

## Consequences

An Asset whose Owner has no configured Account is a **Locked Asset**: it is shown
and reviewable but can never be deleted, and the Execute report names the Owner
whose key is missing. `AlbumResponseDto.contributorCounts` lets the tool state
this up front rather than discovering it at the end.

Timeline Query inherits the same constraint from the other direction: Immich's
search has no owner filter and only ever returns the key holder's own Assets, so
a Timeline Review Set is N searches — one per Account — merged chronologically.
