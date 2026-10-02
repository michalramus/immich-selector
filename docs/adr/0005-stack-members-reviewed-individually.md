# Stack members are reviewed individually

Immich Stacks group bursts and RAW+JPEG pairs under a primary Asset. This tool
expands every Stack via `/stacks/{id}` and presents each member as its own Review
Set entry, rather than treating the Stack as one keep-or-discard unit. Culling a
burst down to its best frame, or keeping a RAW while dropping its JPEG, is exactly
the work this tool is for, and that is impossible if a Stack decides as a whole.

## Consequences

Searches and timeline buckets return only the primary plus a Stack stub, so every
Stacked Asset costs an extra request to expand. Deleting part of a Stack is a
normal outcome here; Immich dissolves a Stack that deletion would leave invalid.
The alternative — showing primaries only — would have silently spared every
non-primary Asset from the cull.
