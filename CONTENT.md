## What this plugin is

One plugin, two capabilities: a `daukle.source` that fetches a producer's manifest from a GitHub
release, and a `daukle.publisher` named `github-release` that uploads what your build produced to
one. A source answers one question, **where does a producer's manifest come from**, and this one
answers it with a GitHub release asset: it builds the download URL from the repository, the version
and a tag template, and fetches `daukle.toml` from the release.

It is the shape to use when the producer is a real project that publishes, rather than a directory
sitting next to yours. For the latter, use `daukle/path`.

## The tag is a template because a tag is the producer's choice

`tag = "greeter-{version}"` exists because a release tag belongs to whoever publishes it, not to
daukle. A repository holding several producers cannot tag one of them `2.0.0`, so the template is
the only form that works for both the single-producer and the multi-producer case.

## Caching comes before the network

A manifest already fetched is served from the cache without a request, so a build that resolves the
same producer twice reaches GitHub once. `DAUKLE_TOKEN` is honoured over `GITHUB_TOKEN` for a
private repository, which lets a build read a producer it is allowed to read without borrowing
whatever token the surrounding CI happens to export.

## Publishing to a GitHub release

The publisher takes files a toolchain built and uploads them as assets on a GitHub release, from one
machine or from several at once, through a `gh` it provisions and pins by sha256. Your repository
holds `daukle.toml` and sources, and no publishing plugin, no `gh` on the host and no token in any
file.

```toml
[toolchains.java]
main = "example.Greeter"

[publish.github-release]
from = "java"
repo = "example/greeter"
files = ["greeter.jar"]

[tasks."publish:github-release"]
dependsOn = ["java:jar"]
```

```sh
daukle publish                   # every destination the manifest declares
daukle publish github-release    # one of them
```

### A publisher cannot order itself, and this is the one thing to read

**No plugin declares `build`, and a publisher may declare no `dependsOn` of its own**, because it
cannot know the toolchain's name until the manifest says `from`. So a destination with nothing wired
uploads whatever was last built, or fails on a file that is not there. The `[tasks."publish:..."]`
block above is not decoration.

### The token is a variable name, never a token

`tokenEnv` names an environment variable and defaults to `GITHUB_TOKEN`. daukle reads it, hands it
to `gh` as `GH_TOKEN` for that one process, and **core never copies, stores or prints a credential**:
`--verbose` traces the tool, the argv and the directory, and never the environment.

A variable that is empty or unset is refused by name before anything runs, because `gh`'s own
message for a missing token says nothing about which variable daukle looked in.

### Which command runs is the forge's answer, not a key

A release is created if there is none and added to if there is one, so asking you to state which one
applies would be asking for something the forge already knows. A new release is a draft until files
have arrived, and in an existing one a host replaces only a file it uploaded or one that names no
host. **Green means public**: the release answering under the tag holds this host's files. When
GitHub's answers leave a doubt, the publish fails and says so.

**Hosts that start a new release at the same moment rely on GitHub showing them each other's draft
within ten seconds.** It took four at most when measured. Should GitHub ever be much slower, a file
can go missing or two releases can appear, mostly but not always with a failed host. If several
hosts publish and that is not good enough, use the steps below: there one host alone creates the
release.

**A file that did not arrive is a failure.** After an upload the sha256 GitHub reports for each file
is compared with the local one, for up to a minute, and a difference is an error naming the file.

A release created here always carries a note, defaulting to the project and version.

### Several hosts, one release

**Give each host's file its own name**, with `{os}` and `{arch}` in `files`: `greeter-{os}-{arch}.zip`
is `greeter-linux-x86_64.zip` on Linux. A release holds one file of a name, so each file's label says
who uploaded it, as in `greeter.zip (linux x86_64)`, and a host that finds its name taken by another
system or architecture stops and says so.

**Two machines of one system and architecture are one host here.** An `ubuntu-22.04` and an
`ubuntu-24.04` job with one file name are both green, and the release holds only the file of the one
that came last, exactly as when one host runs twice. Give them different names.

**Hold the release back until every host has uploaded** with the variable `DAUKLE_RELEASE_STEP`,
which a CI workflow sets and a manifest never does:

| step | runs | does |
| --- | --- | --- |
| `check` | anywhere | looks whether every file of `files` and `once` is there. Needs no token and asks GitHub nothing. Name the publisher with it, `daukle publish github-release`: other destinations do not know the step and publish |
| `open` | once, first | creates the release as a draft, or keeps the draft of a run that failed. Refuses a published release, and a tag that does not exist in `repo`, also when that is not the repository being built |
| `upload` | on each host | uploads `files` to the draft. Green means the files arrived, not that they are public |
| `close` | once, last | uploads `once` to the draft, then publishes it. Run again on its own published release, it succeeds |
| unset | anywhere | `files` and `once` in one go. The first host that is done makes the release public, and the others add to it |

A host that fails leaves a draft nobody can install rather than half a release. **`close` publishes
only what this run uploaded**: a file an earlier run left and no host replaced, or one a person put
into the draft, is named and refused. Delete it from the draft and run `close` again.

**Without steps, any host publishes a draft that a host opened**, also one an earlier run left, with
every file in it. A draft a person made, or `open`, is refused instead: only `close` publishes that.
[`daukle/workflows`](https://github.com/daukle/workflows)' `publish.yml` runs the steps.

### There are no globs

daukle runs no shell, so `build/libs/*.jar` reaches `gh` as a literal asterisk. Spell every file,
and interpolate a version with `{version}`, which is substituted in `files`, `once` and `tag` from
the manifest's own `version`. An asterisk is refused with that sentence rather than left to `gh`.

| key | meaning |
| --- | --- |
| `from` | core's own, required: the toolchain whose derived directory the step runs in |
| `repo` | `owner/name` to release into. Required, and never guessed from the project id, which only resembles one |
| `files` | the files each host uploads, each spelled exactly, relative to that derived directory and inside the project. Takes `{version}`, `{os}` and `{arch}` |
| `once` | files that are the same from every host, such as `../../../daukle.toml`, which `close` uploads once. Takes `{version}` |
| `tag` | the tag to create or add to, `{version}` interpolated. Defaults to `{version}` |
| `tokenEnv` | the NAME of the variable holding the token. Defaults to `GITHUB_TOKEN` |
| `notes` | the release body, used only when the release is created. Defaults to `<project> <version>` |

### What it does not do

**It does not know which hosts there are.** `close` publishes whatever the draft holds, so the order
is the workflow's: `close` waits for every `upload`.

**It does not hand a file from one host to another.** A file published from Windows is replaced from
Windows; publishing it again from Linux is refused until it is deleted on the release.

**It does not publish to Maven, or to GitHub Packages.** A second destination is a second publisher.

**It pins ONE `gh`, not a range**, unlike a toolchain's version table. Which Gradle or JDK a project
builds with is the project's decision and belongs in its manifest; `gh` is this plugin's own
implementation detail, and nothing a user writes names it.

## Where the rest is

The keys, their defaults, the type errors they raise and the token precedence live in this
repository's `wiki/index.md`, which is rendered at <https://daukle.github.io/guide/>.
`AUTHORING.md` is the measured detail for anyone changing the plugin, and
`test/cases/fetches-a-real-release-asset` resolves a real published release.
