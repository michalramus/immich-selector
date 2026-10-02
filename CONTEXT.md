# Immich Selector

A desktop culling tool for Immich: review a set of photos and videos one by one,
mark the ones worth keeping, and trash everything else — including assets uploaded
by other accounts, which Immich itself will not let you delete in bulk.

## Language

### Assets and ownership

**Asset**:
A single photo or video held by Immich.
_Avoid_: photo, image, media, file, item

**Owner**:
The Immich user that uploaded an Asset. Ownership is fixed and decides who may
delete the Asset: nobody but the Owner can.
_Avoid_: uploader, author, user

**Account**:
An Immich user whose API key this tool holds, letting it act as that user. An
Account can delete only the Assets it Owns.
_Avoid_: user, login, profile, credential

**Locked Asset**:
An Asset whose Owner is not among the configured Accounts. Reviewable, never
deletable, and always attributed to its Owner by name rather than hidden.
_Avoid_: foreign asset, undeletable, read-only asset

**Stack**:
An Immich grouping of related Assets under a primary, such as a burst or a
RAW+JPEG pair. Its members are reviewed individually, not as one unit.
_Avoid_: group, burst, bundle

### Reviewing

**Review Set**:
The Assets gathered for one culling pass, drawn from a single Source.
_Avoid_: batch, queue, collection, selection

**Source**:
Where a Review Set comes from: either an Album or a Timeline Query.
_Avoid_: folder, view, mode

**Album**:
An Immich album, including the contributions of every Owner in it.

**Timeline Query**:
A filter over Assets — date range, album membership, media type and others —
gathered from every included Account and merged into one chronological stream.
_Avoid_: search, timeline view, filter

**Review Session**:
One pass over a Review Set, holding the Review State of each Asset and surviving
being abandoned and resumed.
_Avoid_: cull, run, pass, job

**Review State**:
The one state each Asset in a Review Session is in: **Unreviewed**, **Keep**, or
**Discard**.
_Avoid_: status, flag, rating

**Keep**:
A deliberate mark that an Asset is to survive.
_Avoid_: favourite, star, select

**Discard**:
What passing over a seen Asset means. Never marked directly; it is the absence of
Keep on a Reviewed Asset.
_Avoid_: reject, delete, mark for deletion

**Dwell**:
The time an Asset must remain current before it counts as seen. Short of it, an
Asset stays Unreviewed, so spinning through a Review Set condemns nothing.
_Avoid_: hover, linger, view time

### Applying

**Execute**:
Applying a Review Session: every Discard is moved to Trash by its Owner's Account.
Keeps and Locked Assets are left alone. The only operation that changes Immich.
_Avoid_: apply, commit, purge, sync

**Trash**:
Immich's recoverable holding area, and the destination of every Discard. Permanent
deletion is Immich's own concern, not this tool's.
_Avoid_: delete, remove, bin

**Remove from Album**:
Detaching an Asset from an Album while leaving it in its Owner's library. A
distinct operation from Execute, never a synonym for deletion.
_Avoid_: delete from album
