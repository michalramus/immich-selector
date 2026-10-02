# Review marks live in local SQLite, not in Immich

A Review Session's marks are kept in a local SQLite database (via `drift`) and
nothing is written to Immich until Execute. We rejected recording Keep in Immich
itself — as `isFavorite` or as a `keep` tag — because that overloads fields the
user already relies on for real meaning, and leaves debris across the library
after every culling pass.

## Consequences

The library stays untouched while culling, Sessions resume after a restart, and
counts by Review State can be queried over tens of thousands of rows. The cost is
that marks live on one machine only: a Review Session is not portable between
devices, and Immich's own clients cannot see work in progress.
