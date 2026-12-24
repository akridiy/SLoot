# Code signing policy (draft, pending approval)

**Current status.** SLoot's replacement installer is a source-review candidate. No SignPath signing certificate or approved integration is claimed. The old unsigned installer remains on hold; use the manual ZIP. SignPath approval is not guaranteed. A signed installer, if eventually released, would attest to provenance and integrity, not guarantee that antivirus engines or SmartScreen never issue warnings.

## Proposed release process

- All project-controlled source is MIT licensed. No proprietary game code, UE4SS binary, signing key, third-party executable or binary from an old build is included in the replacement installer. The build uses installed Windows system libraries.
- Changes must be reviewed before merge. The owner must designate trusted committers, reviewers and signing approvers; identities and roles are to be confirmed through repository permission groups or public GitHub handles. Do not imply that any named person has accepted a signing role without consent.
- All team members must use multi-factor authentication on GitHub and SignPath. Protect the release branch with reviewed changes and required build checks before signing. Reviewers approve outside contributions and the signing reviewer explicitly approves each candidate release.
- The CI workflow builds from the exact reviewed commit with pinned official actions, verified payload inputs, a fixed compiler entry point and disposable install/update/uninstall tests. It records source commit and SHA-256; it must not download or execute the previous installer or external binary payload.
- Only a CI-issued candidate from the reviewed public source may be submitted for signing after acceptance into a signing program. No local EXE, old release binary, fixture/test executable or unrelated artifact is eligible.
- File metadata for the candidate is ProductName: SLoot, FileVersion: 0.3.3.0, ProductVersion: 0.3.3-alpha. Restrict signing configuration to the exact installer artifact and enforce matching product/version metadata. Verify the signed artifact and certificate before any GitHub/Nexus/ModDB release. Publish its checksum with the release.
- No signing secrets or keys may be placed in the repository. Use only provider-approved integration and per-release human approval. A signing failure or antivirus alert must stop release and be investigated, never bypass security protections.

## SignPath Foundation application

Read the [SignPath Foundation conditions](https://signpath.org/terms). Before applying, confirm that the replacement installer meets its released-form, maintenance, documentation and other eligibility requirements. The currently published safe distribution is the ZIP; the new installer is not released. Do not prematurely release an unsigned candidate to manufacture eligibility. Clarify with the Foundation if a review-only replacement installer can be considered.

If the project is accepted, publish the provider attribution required by SignPath, the verified authors/reviewers/approvers, and the finalized privacy notice on the home page and release/download pages. Establish the provider-approved source-to-artifact configuration and manual signing approval before any signing request. The precise attribution text is not used as a claim until acceptance.

## Privacy

The installer itself performs no network operations. SLoot's voluntary bug report form may transfer data only after the user opens, reviews and explicitly submits it; details and outstanding retention/contact checks are in [PRIVACY.md](PRIVACY.md). UE4SS is independently installed; its own terms and privacy practices apply.
