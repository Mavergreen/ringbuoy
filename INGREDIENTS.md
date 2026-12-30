# Build ingredients

Everything baked into what Ringbuoy ships, and how a change to it reaches a release.

Ringbuoy is **its own upstream**: it is versioned `YYYYMMDD.N` and nothing external releases it.

| Ingredient | Pinned in | Renovate | On a bump |
|---|---|---|---|
| Ringbuoy's own source (own upstream) | `UPSTREAM_VERSION`: the date of the newest source a release carries, bumped by hand | ❌ untrackable: nothing external releases it | a push to `main` that changes what ships publishes |
| clang22: compiles the kext and the updater, and gives the Mach-O readers the build and tests use | `components/clang22/version`, verified against its release's `SHA256SUMS` | ✅ github-releases manager tracks `Mavergreen/clang-22` | builds and tests; publishes nothing by itself (see Declared state) |
| Mavergreen cctools: the ld64 whose `-kext` links `Ringbuoy.kext` | `components/cctools/version`, verified against its release's `SHA256SUMS` | ✅ github-releases manager tracks `Mavergreen/cctools` | builds and tests; publishes nothing by itself (see Declared state) |
| MacOSX10.9 SDK, packaging, signing and updater scripts, Sparkle | `Mavergreen/shipyard@v1` | ✅ github-actions manager tracks the tag | `@v1` moves without the pin changing, so nothing repackages by itself |
| RecaulkPatch | installer verified by `build/stage-provider.sh`, header checked by `build/provider.sh` | pending first compatible release | required at boot |
| `src/kext/`: test-only kernel-file reader and symbol resolver | committed: a copy of Recaulk's at ca82b3e | ❌ untrackable: see Shared code | copied by hand |

## Shared code

Debt, each with its exit:

- `src/kext/` is a byte-for-byte copy of four files Recaulk's RecaulkKPI.kext also compiles. Only test fixtures
  use that copy. The product relies on RecaulkPatch. Exit: a second real change to these files, or a shared home for them.

## Versioning

- self-upstream-date

## Declared state

- upstream: UPSTREAM_VERSION

clang22 and cctools are left out on purpose. A bump of either changes no fix, and every release asks people to restart
their Macs, so a bump ships with the next change to the source.

## Trust

- trust: none: kernel fixes; no TLS

## Conformance deviations

- scheme: Ringbuoy is its own upstream (no one else's release to repackage), so it versions itself by date as YYYYMMDD.N with no -mavericks.N axis
- install-path:Library/Extensions/*: Ringbuoy.kext; 10.9 loads third-party kexts only from here. It is in the manifest's outside list, so uninstalling Ringbuoy removes it
- no-standalone: Ringbuoy is a kext and the LaunchDaemon that loads it, which work only where 10.9 looks for them, so there is no tree that runs from where it is unpacked
- self-upstream-exclude:release-notes/**: release-note sources; not in the pkg
- self-upstream-exclude:comment-reasons: the conventions gate's comment config; not in the pkg
- self-upstream-exclude:.claude/**: an agent's settings for working in this repo; not in the pkg

## Upstream release notes

No upstream release notes: Ringbuoy is its own upstream.
