# Native LaTeX project updates

A saved LaTeX document retains a `LaTeXProjectSession`. Problems and Go to
Definition share its include/bibliography closure and authoritative open buffers.
The macOS host now supplies the kit's `changedFiles` input rather than rereading
every closed dependency once a second.

## Inputs and coverage

`ProjectFileChangeFeed` watches directories with FSEvents file events. A
file-only inode watcher would miss atomic replacement and the creation of a
previously missing dependency. The feed watches nearest existing parents of
missing paths, physical dependency targets, and parents of symlink aliases.
Reachable missing paths remain tracked alongside loaded files.

The stream runs on a separate dispatch queue. Update boundaries flush its
pending events off the main actor. Lightweight `lstat` checks also compare file
identity, size, nanosecond modification/change times, permissions and resolved
path. These bridge the delay between a filesystem syscall and event-service
delivery without reading unchanged source contents. An update still examines
metadata across the tracked set; this is not a claim of sublinear total work.

Text edits, document opening, closing, reverting and URL changes notify project
owners about authoritative in-memory overlays. Open buffers continue to override
disk contents. Closing a buffer returns its dependency to the on-disk version.
Events are coalesced with a 120 ms debounce; they do not require further typing
or a navigation command to refresh Problems.

## Conservative cases

The host passes `nil` (full closed-dependency reads) on initial coverage, changed
tracked paths or watch roots, dropped/coalesced event gaps, watched-root changes,
and application reactivation. A failed or cancelled update also invalidates its
consumed batch, so retry cannot silently reuse a missed source change.

An event or metadata change during analysis causes a fresh pass before publishing
that result. Retries are bounded and rescheduled for continuously changing
projects. This detects races around individual reads; it does not provide a
filesystem transaction or an atomic multi-file snapshot.

If a stream cannot start, analysis remains conservative and the host retries at
one-second intervals. Normal operation has no project polling timer. Document
closure disposes coverage and cancels queued refreshes; format and URL changes
invalidate the preceding project request.

## Ownership

This adapter is macOS/AppKit code. Dependency interpretation, source facts,
selective semantic indexing and binding invalidation remain in
LaTeX-LanguageKit 0.4.5. ModEditCore and the package dependency pins are unchanged.
The iPad host would need its own coordinated file-provider input feed before
opting into selective disk updates.

Apple documents the delivery barrier in
[FSEventStreamFlushSync](https://developer.apple.com/documentation/coreservices/1445629-fseventstreamflushsync)
and the required fallback after lost/coalesced events in
[Using the File System Events API](https://developer.apple.com/library/archive/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html).

## Verification

`ProjectFileChangeFeedTests` and `LaTeXProjectNavigationTests` exercise filesystem
changes and the retained editor session. Run:

```sh
swift test --filter 'ProjectFileChangeFeedTests|LaTeXProjectNavigationTests'
```

The selective-read assertions distinguish disk loads from parsing: an unchanged
project should perform neither; editing a chapter should read and parse that
chapter while retaining its unchanged sibling. Event-driven tests await actual
Problems changes, with a bounded deadline instead of assuming a fixed OS latency.
