# vetra-labs-workflows

The release workflow a Powerhouse project calls to publish a version to the
Vetra Labs install it is connected to:

- **image**: `<project>/cli:<version>` in the install's Harbor, which Labs runs
  the project's environments from;
- **installers**: the desktop host built on Windows, macOS (Apple Silicon) and
  Linux, attached to the version in Labs, which offers them for download and
  as updates to installed apps.

## The caller

`ph init` writes it as `.github/workflows/vetra-labs-release.yml`. For a project
made before, add it by hand:

```yaml
name: Vetra Labs release
on:
  workflow_dispatch:
    inputs:
      version:
        description: The version to release, e.g. 1.0.0 (its tag v<version> must exist)
        required: true
permissions:
  contents: read
  id-token: write
jobs:
  release:
    uses: powerhouse-inc/vetra-labs-workflows/.github/workflows/release.yml@v1
    with:
      version: ${{ inputs.version }}
      labs-url: ${{ vars.VETRA_LABS_URL }}
      # pnpm projects without packageManager in package.json:
      pnpm-version: "11.5.0"
    secrets:
      TAURI_SIGNING_PRIVATE_KEY: ${{ secrets.TAURI_SIGNING_PRIVATE_KEY }}
```

Pass the update key by name, not with `secrets: inherit`: this workflow needs
that one secret and no other.

## What turns it on

| Job | Runs when |
|---|---|
| plan | always; its summary says what runs and why the rest doesn't |
| image | the repository variable `VETRA_LABS_URL` names the install (`https://<domain>`) and the repository is connected to it in Labs (Apps → Connect a repository) |
| installers | as image, and `hosts/desktop/app.json` has `updates` (`ph generate desktop-shell`, then `updates.endpoints` = `https://get.<domain>/updates/<package>/{{target}}/{{arch}}/{{current_version}}` and the update key's public half as `updates.pubkey`); the secret `TAURI_SIGNING_PRIVATE_KEY` holds the private half; `@powerhousedao/ph-cli` 6.4.0-next.16 or newer |

To release: tag `v<version>` on a commit whose `package.json` says that
version, publish the package to the install's registry (`ph publish`), then
Actions → Vetra Labs release → Run workflow, on `main` (or another release
branch). Labs serves a release's run only.

Re-run failed jobs only: a job that attached its installers fails on a rerun,
since a rebuild never has the same bytes and Labs never replaces a file. A fix
that needs a new commit needs a new version.

The project's package manager is pnpm or npm (by its lockfile). A project with
its own `hosts/cli/Dockerfile` builds its image with it; otherwise with
`image/cli.Dockerfile` from here.

## Versions

Releases are tagged `v1.0.0`, `v1.0.1`, … and never move. `v1` points to the
newest `v1.x.y` and is moved by hand. A change that a caller or a project has
to follow (an input, a required file) is `v2`.

Every job runs this repository's scripts from the commit the caller
referenced: a caller pinned at `@v1.0.0` runs `v1.0.0`'s scripts.

## Trust

Whoever can change what `v1` points to runs code in every connected project's
release, with that project's identity for Labs and its update key. So:

- `main` takes changes by pull request with a code owner's review (CODEOWNERS);
- release tags (`v*.*.*`) are created only by the repository's admins and can't
  be changed or deleted by anyone;
- `v1` … `v9` are created, moved and deleted only by the repository's admins,
  and a major tag moves only to a release tag;
- every action the workflows use from another repository is pinned to a
  commit; Dependabot proposes updates as pull requests.

## Tests

`for t in scripts/*.test.sh; do bash "$t"; done`; CI runs them on Linux, macOS
and Windows, and lints the workflows with actionlint.
