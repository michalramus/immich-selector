# The "cannot execute twice" guard is keyed by Source identity

Execute must refuse to run a second real deletion over the same Review Set. A
full persisted Review Session — the entity that would naturally carry an
`executedAt` — is issue #9's job ("Session resume and Source diff") and
hasn't landed: today a Session is only an ephemeral `ReviewSession` provider
over a `Source`, never written to the database. Inventing a Sessions table
now, to hang one boolean off of, risks being redesigned or duplicated the
moment #9 defines the real shape (resume state, diff bookkeeping) it needs.

Execute instead stores `executedAt` in a small `ExecutedSources` table keyed
by `Source.executionKey` — a deterministic string (`album:<id>`, or
`query:<canonical JSON>` for a Timeline Query) derived the same way
`Source`'s own `==` is. This is the minimal thing that satisfies "a Session
is marked executed and cannot be executed again" today, without presuming
what #9's Session entity will look like.

## Consequences

Re-running Execute over the *same* Source a second time is permanently
blocked, regardless of which Session instance you'd be doing it from —
there is no Session instance today, just the Source itself. This matches
the spec's intent: what the guard actually protects is Immich-side state
reachable through that Source's identity, not a particular Session object.

When #9 introduces real persisted Sessions, it should either adopt
`executionKey` as (part of) its own Session identity, or explicitly migrate
`ExecutedSources` into whatever it defines — a concrete follow-up hook, the
same way ADR-0002 leaves `AlbumResponseDto.contributorCounts` as the thing
later work should read rather than re-deriving.
