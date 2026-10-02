# Reviewed is earned by dwelling, not by passing

Discard is never marked explicitly — it is what passing over an Asset means — so
"having been seen" is the only thing separating a judgement from an accident. An
Asset therefore becomes Reviewed only after remaining current for a **Dwell**
period of roughly 250 ms; holding the arrow key down leaves the Assets that flew
past still Unreviewed.

## Consequences

Execute can report `Keep / Discard / Unreviewed` honestly and refuse to run until
Unreviewed Assets are resolved, which is the safeguard that makes a
keep-only input scheme safe. Without Dwell, one held key would be hundreds of
silent Discards. Bulk `Reviewed` / `Unreviewed` actions exist as the manual
override for Assets judged from the grid rather than the viewer.
