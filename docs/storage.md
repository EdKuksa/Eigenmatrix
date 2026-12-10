# Storage

Where the server keeps its data, how to put the media on a disk of its own,
and how `eigenmatrix` checks that there is room. What each folder holds:
[files.md](files.md).

## Layouts

### One disk

The default. Everything is in `DATA_DIR`: the database
(`DATA_DIR/postgres`), the media store (`DATA_DIR/synapse/media_store`:
every file uploaded here, the copies of other servers' media, link
previews), the bridges' folders and the generated configuration. Backups go
to `BACKUP_DIR`, which is better on another disk
([backups.md](backups.md#a-copy-on-another-machine)).

### Media on another disk

The media store usually grows far larger than the rest. To keep the database
on a fast disk and the media on a large one, set `MEDIA_DIR` in
`config.env` to a folder on that disk:

    MEDIA_DIR=/mnt/disk2/matrix-media

- It must be a full path, outside `DATA_DIR`, `BACKUP_DIR`, the secrets
  folder and the folder `eigenmatrix` is in, and none of them inside it.
- `eigenmatrix` never makes this folder. Make it (or mount the disk) first.
  A folder that is missing is refused, so that a disk that is not mounted is
  never taken for an empty one.
- The homeserver sees it at `/media` (`media_store_path: /media`). When a
  dedicated media worker is enabled (`synapse-media-worker`), `MEDIA_DIR` is
  mounted exclusively on `synapse-media-worker` rather than on main `synapse`
  or other workers ([workers.md](workers.md)). Docker never creates the folder
  automatically: if it is missing, the homeserver does not start.
- The folder must belong to `RUN_UID` (`chown RUN_UID:RUN_GID <folder>`;
  `eigenmatrix` refuses another owner and says this). It gets mode 700, as
  the media store in `DATA_DIR` has.
- Everything `eigenmatrix` does inside a media folder (counting, copying,
  writing the mark, deleting an old copy, putting a restored archive's
  media in place) runs as `RUN_UID`, never as root, so whatever the
  homeserver puts there leads nowhere it could not go itself
  ([security.md](security.md#what-a-service-puts-in-its-own-folder)).
- On a new server, set it before the first `up`. On a server that already
  has media, set it and then move the media there
  ([Moving the media](#moving-the-media)).

The first time `eigenmatrix` uses the folder it writes a mark into it,
`.eigenmatrix-media`: the server's name and its signing key's public half,
no secret. From then on `up`, `update`, `boot`, `backup`, `restart` and the
other commands that start the homeserver or read its media refuse, before
anything is written or started (`down`, `status`, `logs`, `doctor`, the
account commands and `secrets unlock` work all the same):

- a `MEDIA_DIR` that is not there, or is empty, once this server has kept
  its media there (the stamp next to `config.env` records where:
  [troubleshooting.md](troubleshooting.md#the-servers-data-is-not-where-it-was)).
  The message asks whether the disk is mounted. Mount it and run the
  command again;
- a folder whose mark names another server;
- a folder that holds other files and no mark (one that holds a media
  store, copied there by hand, is taken);
- a folder that a move left as an old copy (below), `DATA_DIR`'s own media
  folder included;
- a changed `MEDIA_DIR` while the media is still in the old place, whatever
  the new place holds: move it with `eigenmatrix media move`, or set
  `MEDIA_DIR` back. A copy you made yourself: `eigenmatrix media adopt`
  ([below](#a-copy-made-by-hand));
- a changed `MEDIA_DIR` while the old place, on a disk of its own, is not
  mounted.

An empty `MEDIA_DIR` (or one naming `DATA_DIR/synapse/media_store`) is the
default place, and everything `eigenmatrix` writes is then exactly as without
the setting.

### Network shares

- **The database and local service state never go on a network share** (NFS,
  SMB/CIFS): PostgreSQL requires local file locking and write ordering, and a
  transient share drop can corrupt it. Keep `DATA_DIR` on a local disk. The
  same applies to SQLite databases and stateful folders kept inside `DATA_DIR`:
  the iMessage bridge (`bridges/imessage/`), `bridge-irc`, `draupnir`, `ntfy`,
  `baibot`, `fetchery-bot`, `music-bot`, and persistent managed `valkey`
  (RDB/AOF snapshots).
- **The media can be on a share**, as long as `eigenmatrix` can do there
  what it does on a disk. The homeserver writes each file once, under a
  name of its own. `eigenmatrix` enters the folder as root (to tell an
  unmounted share from the media), checks that it belongs to `RUN_UID`, and
  does everything inside it as `RUN_UID`. So:
  - NFS: export it with `no_root_squash` to this host. **A root-squashed
    share is not supported**: root cannot enter a folder of `RUN_UID`'s that
    only its owner may open, and `eigenmatrix` refuses to start (it cannot
    tell the share from an empty folder).
  - SMB/CIFS: mount it with `uid=` and `gid=` set to `RUN_UID` and
    `RUN_GID`, so that the folder and every file are theirs.
- A share that is not mounted at boot looks like an empty folder. The mark
  makes `eigenmatrix` refuse to start on it; the containers Docker restarts
  by itself after a reboot do not start either, because Docker never makes
  the folder it mounts.
- A share is slower: uploads and downloads of large files take longer, and
  `eigenmatrix media` counts the files for at most 30 seconds.

A user share on Unraid (`/mnt/user/...`) is another file system in this
sense, with its own free space: see [unraid.md](unraid.md#where-the-data-goes).

## Moving the media

After changing `MEDIA_DIR` (to another disk, or back to empty for
`DATA_DIR`):

    ./eigenmatrix media move

1. Checks the old place: there, this server's (its mark, on a disk of its
   own), not an old copy. A disk that is not mounted is refused, as `up`
   refuses it.
2. Checks the new place: there, not another server's, no media in it (an
   old copy a move left there included: delete it first), and room for the
   media and for as many files and folders (inodes). Nothing has stopped
   yet.
3. Stops Synapse and all running Synapse workers; the rest of the stack runs on.
4. Copies the media with `cp`, as `RUN_UID` (modes, times and links kept; a
   link is copied as a link), skipping what is not media: the mark,
   `lost+found`, a NAS's `.snapshot`, `#recycle` and `@eaDir`, and what
   restores set aside. Then compares the two copies: the number of files and
   their bytes. When the old place lost files since a move was cut short
   (the homeserver ran meanwhile), the new place holds more: that is said,
   and taken. When the copies differ otherwise, the move stops and shows
   how; `eigenmatrix media move --accept-target` takes the new place as it
   is (not together with `--delete-old`: the old copy may hold the only copy
   of what the new place lacks).
5. Switches to the new place before anything starts: writes the mark there,
   marks the old place as an old copy (below), and records the new place
   next to `config.env`.
6. Starts the server as `up` does.
7. Keeps the old copy and says where it is and how much it holds, unless
   `--delete-old` is given or you type `delete` when asked at a terminal.
   Either way it is deleted only once the homeserver is ready on the new
   place.

`DATA_DIR/media.moving` records how far a move has got. Until it has
switched, every command that would start the homeserver refuses and says
so. Run `eigenmatrix media move` again after it was cut short (a reboot,
Ctrl-C, a disk that filled up): before the switch it copies again and
checks; after the copy was checked, it only switches. The old copy is
untouched until the switch.

The move waits for another `eigenmatrix` that runs (a backup, an update), as
every command that changes the server does.

### Old copies

The place a move left keeps the media as it was, with a file
`.eigenmatrix-media-retired` in place of the mark: where the media went, and
when. `eigenmatrix` refuses that place as `MEDIA_DIR` (or, for `DATA_DIR`'s own
folder, an empty `MEDIA_DIR`): the uploads since the move are not in it.
`eigenmatrix media` lists old copies with their size, and `doctor` points
them out.

    ./eigenmatrix media delete-old                 # the one old copy there is
    ./eigenmatrix media delete-old /mnt/disk1/media   # or this one
    ./eigenmatrix media delete-old --set-aside     # what restores set aside

`delete-old` asks first (`--yes`: without asking). It deletes only a folder
with that file in it, never the media in use (also by another path), never
through a link, and leaves `lost+found`, a NAS's own folders and what restores
set aside there.

To move the media back to a place it was in before, delete the old copy
there first, then set `MEDIA_DIR` and run `eigenmatrix media move`.

The deletion runs as `RUN_UID` in the folder that was confirmed: after you
answer, `eigenmatrix` enters it again, checks it is that folder (its device
and inode) and still an old copy, and deletes inside it only, on its own
file system.

### A copy made by hand

To use a copy of the media you made yourself (from a backup
disk, say): put it in a folder of `RUN_UID`'s, set `MEDIA_DIR` to it, then

    ./eigenmatrix media adopt

The place the media was in must be readable: there, its disk mounted, and
this server's. It shows what the folder holds, what the place before holds
and which of its files the folder lacks, asks (`--yes`: without asking),
then stops Synapse and any running workers, marks the folder as this server's
media, marks the old place as an old copy, records the new place and starts the
server.
When the old place is lost for good and you have the media from elsewhere:
`eigenmatrix media adopt --old-lost` goes ahead without it, and leaves it as
it is.

## Backups and restores

A backup takes the media from wherever it is, under the same names
(`synapse/media_store/...`) in either layout, so an archive does not depend
on where the media was. Its manifest says where it was, for information
(`media_location=in-data` or `media_location=separate`), and how much each
part takes unpacked, which a restore checks its room by. `--no-media`
leaves the media out as always. The mark, old copies, what restores set
aside and a NAS's own folders are never in an archive.

A restore puts the media where this host's `MEDIA_DIR` says: an archive of a
server with its media on another disk restores onto a host without
`MEDIA_DIR`, and the reverse. With `MEDIA_DIR` set:

- the folder must be there (it is never made);
- a folder whose mark names another server is refused, also with
  `--force`;
- an archive made with `--no-media` leaves the folder as it is (the restore
  says so), and needs no `--force` for it;
- media already in it is refused unless `--force`, which sets it aside
  inside the folder, as `.before-restore-<time>` (a rename on that disk,
  never a copy to another). `eigenmatrix media` lists what is set aside,
  and `eigenmatrix media delete-old --set-aside` deletes it;
- the homeserver is stopped before the media is unpacked into the folder
  (and started again if the restore stops before anything is replaced);
- the archive's media is unpacked straight onto the folder's disk, so
  putting it in place is a rename too;
- the mark is written for the restored server.

See [backups.md](backups.md#restoring).

## Free space

### Before a backup, a restore, an update and a move

Each checks the room it needs before anything stops, and refuses a shortfall,
saying how much is needed and how much is free, on which file system.
Nothing has stopped or changed then.

| Command | Where | How much |
|---|---|---|
| `backup` | `DATA_DIR`'s disk (the dumps are staged there) | the dumps, plus, coordinated with media, `DATA_DIR`'s other files |
| `backup` | `BACKUP_DIR` (or `--output`) | the dumps, `DATA_DIR`'s files and the secrets, and the media, 10% more (compression is not counted: media is mostly compressed already) |
| `restore` | next to `DATA_DIR` | what the archive takes unpacked but the media, and, with the bundled database, the databases' size it recorded; with the media too when it goes into `DATA_DIR`; 10% more |
| `restore` | `MEDIA_DIR`, when set | the media's size and files as the archive recorded them, 10% more |
| `update` | as `backup` | the coordinated backup it takes first |
| `media move` | the new place | the media's size, 4 KB more for each file and folder, and that many inodes |

Where two of these are on one file system, their needs are added up. A
backup takes the dumps and files at the size the last backup recorded
(`backup.last`), 20% more for growth; the first backup, without one, half
the databases' size for the dumps (on an external server each part's role
asks for its own database's size, so no administrator is needed for it).
It measures the media before anything
stops (one look at every file, which the manifest records). A restore of
an archive without these sizes (or one whose manifest it cannot read
first) takes the archive's size twice next to `DATA_DIR` and once and 10%
more in `MEDIA_DIR`.

`--force-space` (on `backup`, `restore`, `update` and `media move`) goes ahead
all the same, and says so. What that risks: a file system that fills up half
way fails the command. A backup then starts again what it stopped and
leaves no archive; a restore stops with the old server set aside and the new
one not complete (restore the archive again once there is room); a move
leaves the old copy as it was. Meanwhile everything else on that file
system (the database, uploads) cannot write either.

Some file systems report no inodes at all (btrfs, ZFS, many network
shares, tmpfs without a limit): they have no inode limit that can be
checked, and that is not taken for "full".

### doctor and status

`eigenmatrix doctor` looks at each file system that `DATA_DIR`, `MEDIA_DIR`,
`BACKUP_DIR`, the scratch folders (`DATA_DIR/scratch`) and Docker's root
folder (its images and containers) are on, once each:

| Free | doctor says |
|---|---|
| `DISK_WARN_PERCENT` (default 15) or more | ok |
| less than `DISK_WARN_PERCENT` | a hint |
| less than `DISK_FAIL_PERCENT` (default 5) | a failure |

The same for the inodes, where the file system has a limit. Both settings
take whole numbers from 0 to 50, and `DISK_FAIL_PERCENT` must not be above
`DISK_WARN_PERCENT`: `DISK_FAIL_PERCENT=0` switches the failure off, both 0
the whole check. `doctor` also fails while
`MEDIA_DIR` is not there, or while a move is cut short.

`eigenmatrix status` shows one line for each file system: which of
`DATA_DIR`, `MEDIA_DIR` and `BACKUP_DIR` are on it, its size and what is free.

`up` does not refuse to start for lack of space: a full disk is a reason to
make room, not to leave the server down. Under `DISK_FAIL_PERCENT` on the
disk of `DATA_DIR` or `MEDIA_DIR` it says so, as a warning.

`doctor`, `status` and `eigenmatrix media` give each look at a folder a few
seconds (the media count 30), so a share that does not answer is
"cannot tell", not a command that hangs.

## How much media there is

    ./eigenmatrix media

Says where the media is, the file system under it and what is free there,
and how much it holds: the files uploaded here, the copies of other servers'
media and the link previews, each with their thumbnails. It counts for at
most 30 seconds; on a very large store or a slow share it then says
"more than" what it counted. It also says how long copies of other servers'
media are kept (`REMOTE_MEDIA_KEEP_DAYS`, [homeserver.md](homeserver.md)),
and lists old copies a move left and what restores set aside, with their
sizes.

    ./eigenmatrix media purge-remote 30

Asks the homeserver once to delete its copies of other servers' media that
nobody here opened in the last 30 days (Synapse's purge-media-cache admin
API), and says how many it deleted and what that freed. The originals stay
on their servers, so a copy is fetched again when someone opens it. Files
uploaded here are never deleted this way. To do it all the time, set
`REMOTE_MEDIA_KEEP_DAYS`.

To list, quarantine, protect, or delete individual local or remote media items
by user or room, see
[admin.md](admin.md#media-inspection-and-quarantine).
