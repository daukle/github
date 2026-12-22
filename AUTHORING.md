# Authoring notes

`plugin.lua` and `lib/` are the whole plugin, published together as one tar asset and acquired
by a `[plugins]` table entry naming `daukle/github@<range>`. **One chunk holds two capabilities**:
the `github-releases` SOURCE and the `github-release` PUBLISHER. Until `1.1.0` the publisher was its
own repository, `daukle/github-release`, because core refused a source beside `exec`; `daukle 0.8.0`
lifted that (`D-133`) and the two merged (`D-136`).

## Why one chunk may hold `exec` beside a source

**The grant is temporal, not per kind.** The chunk declares `exec` and `provision` for the
publisher, and core withholds both from the source's `load` by name (`daukle 0.8.0`), and from
everything outside a task or publish callback (`daukle 0.8.1`). So the source cannot start a process
even though its chunk may. `api = 2` is what makes a core older than `0.8.0` refuse this chunk by
name rather than with a declaration error.

## The source

Fetching a producer manifest published as a GitHub release asset. A source block needs `repo` and
`version`; `asset` defaults to `daukle.toml` and `tag` to `{version}`, with `{version}` substituted
into the tag template. The body is cached before the network is touched, and it is parsed inside
the cache producer as well as after it, so an unparseable body is never served from cache.

Both optional keys **raise on a wrong type**, which `daukle/c` does not do for its own optional
key. That difference is faithful to the C each replaced, and is stated here rather than inferred.

`DAUKLE_TOKEN` wins over `GITHUB_TOKEN`, so a daukle-specific token cannot be shadowed by whatever
the surrounding CI already exports.

## The coverage gap, stated rather than hidden

**This repository tests its validation and nothing else.** Four of the five assertions
`test_source_github.c` carried needed a local HTTP server: the release-asset URL it builds, the tag
template substitution, serving a second load from the cache, and refusing to serve one repository's
manifest for another. This plugin hardcodes `https://github.com/...` with no injectable base, so
none of the four can run offline, and daukle's suite must stay offline by spec section 7.

They are not lost. They are recoverable from history until someone needs them and cannot find them:

```sh
git -C /path/to/daukle show b77a2b0^:test/test_source_github.c
```

Closing this needs either an injectable base URL in the plugin or a live test gated behind an
environment variable and pointed at a real release. Neither is done. `D-9` in the daukle queue
tracks exactly this class of gap.

**One more thing nothing detects:** this plugin and `src/plugins_remote.c` in `daukle/daukle`
implement the same `DAUKLE_TOKEN` over `GITHUB_TOKEN` rule in two languages, and no test compares
them. If one changes, the other will not follow and nothing will say so.
## Conventions this repository is held to

These are set here because they are cheap to set at publication and expensive to change
afterwards. They apply to all five extracted plugins.

**An optional key with the wrong type.** Whether it raises is a per-plugin decision, not a rule:
`daukle/github` raises on a non-string `asset` or `tag`, `daukle/c` does not raise on its optional
`sha256`, and both are faithful to the C they replaced. Each repository states its own answer
rather than leaving the reader to infer one.

**Every error carries a `plugin.lua:<line>:` prefix.** Lua's `error()` adds it and the C this
replaced never had it. A test asserting on a message must assert on a clause, never on a token that
could also appear in the file path the message echoes.

## Tests

`test/cases.sh` runs every directory under `test/cases/` against a real daukle, because this
plugin's output is a host verb's formatting and a stub of that verb would be testing the stub.

- a case with `expected/` must sync cleanly and match every file in it, byte for byte
- a case with `expect-error.txt` must fail with a message carrying that clause
- every success case is synced **twice** and must match after both, so applying twice equals
  applying once for every case rather than only the one that remembered to say so
- a case whose `expected/` is empty is a failure, not a pass

```sh
DAUKLE=/path/to/daukle sh test/cases.sh
```

With no `DAUKLE`, the runner looks for a build under `.daukle/`, which is where CI checks
`daukle/daukle` out. **A source case names its plugin as `./plugins`, a directory**: the chunk
requires `lib/gh`, and a plugin named as a single file has no modules.

The publisher's cases live apart, under `test/publish/`, with their own runner and the pin check,
because their layout differs (a fixture toolchain and a `task` file per case) and merging the two
runners would change what each case proves. Run them with `DAUKLE_PUBLISH_E2E=1` to include the one
that provisions `gh`.

`.gitattributes` pins `* -text`, and it is load bearing rather than tidy. daukle writes LF on every
platform, so a checkout under `core.autocrlf=true` rewrites the fixtures and the byte-exact cases
fail on Windows for a reason that has nothing to do with the plugin. Measured on Windows, not
assumed: removing the file and re-checking out reproduces the failures.

## The publisher: what core does and does not do with the token

**Measured 2026-10-13 rather than assumed, because the design depended on it.** Core's credential
handling is narrower than "an env allowlist":

- **`daukle.env` gates exactly two names**, `DAUKLE_TOKEN` and `GITHUB_TOKEN` (`CORE_CREDENTIALS`,
  `src/lua/lua_verbs.c:67`), and refuses them unless the chunk declares them in `env`. **Any other
  name is readable undeclared**, which is what makes a free-form `tokenEnv` work at all.
- **A child process is scrubbed of those same two names, and only when undeclared**
  (`fr_lua_verbs_env_to_scrub`). This plugin declares both, so neither is scrubbed and `gh` also
  inherits an ambient `GITHUB_TOKEN`.
- **`report_verbose_exec` prints the tool, the argv and the cwd and never the environment**
  (`src/lua/lua_verbs.c:1013`), which the publishing spec turned from an accident into a
  requirement. The composing test case depends on it.

**So the refusal for an empty `tokenEnv` is worth its lines**: a project with an ambient
`GITHUB_TOKEN` would otherwise publish through inheritance while the key the manifest names was
unset, which is a success nobody asked for.

## The archive layout is NOT uniform, and Windows is the odd one

**Measured against all three shapes on 2026-10-13, because assuming they agreed would have failed on
the host this was written on:**

| asset | layout |
| --- | --- |
| `gh_<v>_linux_<arch>.tar.gz` | `gh_<v>_linux_<arch>/bin/gh` |
| `gh_<v>_macOS_<arch>.zip` | `gh_<v>_macOS_<arch>/bin/gh` |
| `gh_<v>_windows_amd64.zip` | **`bin/gh.exe`, no leading component at all** |

The unpacker strips nothing, so `lib/gh.lua` returns a full `executable` path rather than a `home`
for the caller to concatenate. That keeps the asymmetry at the table boundary instead of leaking it
into `plugin.lua`, and it is why this table's shape differs from `daukle/java`'s `lib/jdks.lua`.

**There is no `windows/aarch64` asset**, so that host is refused by name.

## `lib/gh.lua` is NOT exported

`exports` on `daukle.plugin{}` governs what ANOTHER plugin may require; a chunk's own
`daukle.require("lib/gh")` needs no entry. `daukle/java` exports `lib/jdks` because `daukle/gradle`
consumes it; nothing consumes this table, and it is an implementation detail rather than a surface.

## Several hosts and one release (`lib/release.lua`)

Every call runs with `check = false`, which returns the exit code instead of raising, since the
sandbox has no `pcall`. A look that fails is reported and nothing is created: guessing "no release"
would make a second one.

**`gh release create` loses files when several hosts run it, in two ways.** It creates a draft, fills
it and publishes it. Measured 2026-10-28 with three processes on one machine: whoever publishes
second fails, and gh deletes its draft with the files in it. Measured 2026-12-22 with three runners:
when two hosts publish in the same second, **GitHub accepts both, and two releases carry one tag**.
gh exits 0 on each host, and only one of the releases answers under the tag. That happened in two
rounds of four, so falling back to `upload` on gh's messages cannot be the whole answer.

So hosts settle on one draft before anything is public:

1. A host that finds no release creates an **empty draft**, titled `<tag> (<os> <arch>)`.
2. It looks five times in about ten seconds and collects every draft of the tag, until its own was
   among them. **The oldest, by id, is the one all hosts keep.**
3. A host whose own draft is younger **gives it up**: it retitles it `<tag> (given up by <host>)`, then reads it by
   id, and deletes it only when it is empty. A draft that holds a file stays, and the host fails.
4. Every host uploads to the kept draft and then reads it by id. One given up meanwhile fails the host.
   Whichever order the two do this in, one of them sees the other.
5. **Every host publishes the kept draft when its files are there**, not only the one that opened it: that
   one may be gone, and a draft nobody publishes would be green and not public. Before that no older
   draft and no published release may stand beside it, in the listing or under the tag.
6. A host is green when the release answering under the tag holds its files.

A draft given up counts for nothing, wherever releases are listed, so one a host died over never blocks
its tag. The same system and architecture removes it, when it is empty, the next time it publishes or
opens that tag.

**What this rests on.** GitHub's listing lags: a host was shown another's draft and not the one it
had just created. Measured the same day from one runner, 37 times three drafts at once and 878
listings: a draft was listed after at most 3.8 seconds, and never a younger one without an older
one. The rule holds while the lag stays below those ten seconds. In a simulation of three hosts
where every release lags on its own, 3000 orders each, nothing went wrong up to 12 calls of lag; at
20 calls 26 orders failed red and none lost a file; at 40 calls, far longer than the hosts wait, up
to 5 published twice or lost a file.

On a repository with immutable releases, use the steps: here the first host done publishes, and the
others could add nothing more.

**`open` writes the ids of the files it finds into the draft's notes**, as an HTML comment that `close`
takes out again. A host that uploads its file anew gives it a new id, so an id that is still there at
`close` belongs to an earlier run. Nothing is deleted, and re-running only the failed jobs keeps the
files of the others.

**Two things GitHub does to a change of a draft**, measured 2026-12-22 with three runners. A `PATCH` that
does not name the tag takes it away and makes it `untagged-<hash>`, so every change names it. When
several hosts publish one draft in the same second, one gets a 200 and another a bare 422, so a
refused publish is looked at before it counts.

**Everything goes through `gh api` by release id** (`lib/api.lua`). `gh release` finds a release by its
tag, and while several hosts each have a draft it uploads to any of them.

**The guard is the asset's label** (`lib/assets.lua`), `<name> (<os> <arch>)`, or `(all hosts)` for
`once`. It is read before the upload and again after it. In between, GitHub is the guard: it refuses a
name taken since the look with a bare 422, or a 404 while the other upload is still running, and the
release then says whose it is. Measured 2026-12-22 with gh 2.102.0: a label comes back exactly, and
each asset's `digest` is there at the first look after the upload. GitHub renames a file it does not
like (`b c.jar` is served as `b.c.jar`) and keeps the label, so the label is asked first, and a file
stored under a name that belongs to another is refused.

**There is no clock in the sandbox**, so "a minute" is 20 looks two seconds apart, and the pause is
the host's own `sleep`, or `ping` on Windows, which ships no program that sleeps without a console.

## The publisher's tests, and what they deliberately do not cover

`test/publish/cases.sh` runs every directory under `test/publish/cases/` against a real daukle.
`test/publish/pins.sh` checks every row of `lib/gh.lua` against the `checksums.txt` the release
publishes, **fails on a row it cannot parse** rather than skipping it, and both negative controls
were run: a wrong digest fails, and a row with no digest fails to parse.

**NOTHING PUBLISHES, on any runner, ever.** The composing case asserts the first command from
daukle's own `--verbose` trace, which is printed before the exec, naming a repository that does not
exist and a token GitHub answers with 401.

**What two hosts do to each other is tested in `test/unit/`**, plain Lua run inside daukle:
`lib/api.lua` is handed its `gh`, so `fake_github.lua` stands in for GitHub and acts as the second
host between two calls. Both modules answer a problem instead of raising, because a test in the
sandbox could not catch it. That fake is only as good as the measurements above, so the real thing is
measured on `daukle/sandbox` with three runners, by hand.

**A case's `expect-error.txt` holds ONE clause, not several.** The harness reads the whole file and
greps `-F`, which treats several lines as alternatives, so a two-line file asserts an OR while
reading like an AND. `expect-output.txt` is the one that loops per line. Measured in
`daukle/gradle`'s harness while writing a two-line expectation there.

**The fixture toolchain is the smallest thing that satisfies `from`.** A publish step runs in a
toolchain's derived directory and carries its context, so a publisher cannot be exercised without a
declared toolchain; `test/publish/cases/*/fixtures/toolchain.lua` declares one that builds nothing.
