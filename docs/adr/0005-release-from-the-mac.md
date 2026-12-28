# Release from the Mac, not from GitHub Actions

Releases are built, signed and notarized on the maintainer's Mac with `scripts/release.sh`. GitHub Actions could do it when a tag is pushed, but it would need the Developer ID certificate and the notary credentials as secrets. If they leaked, someone could sign apps as us.

To tie a release to its commit, the script only accepts a signed tag whose commit is on `main`, builds that commit's files, and stores the commit in the app. Immutable releases then lock the tag and the zip when the draft is published, and GitHub adds a release attestation.

## Considered options

- **Build and sign in GitHub Actions.** It adds a build attestation, GitHub's own word that the zip was built from the commit.
- **Build in GitHub Actions, sign on the Mac.** The key stays here, but signing changes the app, so the attestation doesn't match the zip people download.

## Consequences

- The release attestation proves which zip was published for a tag and commit. That the zip was built from that commit is still our word.
- A published release can't be fixed. A mistake needs a new version.
