# Releasing MyTV

A release is a tag on `main`. Pushing it starts the release workflow
(`.github/workflows/build-electron.yml`), which runs the tests, builds the
packages and generates a draft GitHub release.

## 1. Update the ChangeLog

Review the commits since the last release and ensure the notable work is noted in [CHANGELOG.md](../CHANGELOG.md) under
`## Unreleased`. The release script (`scripts/changelog.js`) will add the version marker for the new release and collect the changes for the release notes.

## 2. Add the release tag

Ensure `main` has no pending changes to submit or push and use:

```bash
npm run release -- 0.7.0
```

to run `scripts/release.js`. The script asks for confirmation and then:

- sets the version in `package.json` and regenerates the Flutter app's copy of
  it (`npm run gen:flutter-metadata`);
- dates the changelog section, taking the Unreleased notes when there is no
  section for the version yet;
- commits, tags `v<version>`, and pushes `main` and the tag together.

The script refuses to run with uncommitted changes, from another branch, when `main`
differs from GitHub, when the tag already exists, or when the changelog has no
notes for the release.

## 3. Wait for the github workflow to finish

A failed build leaves a draft
with some files. To clean up before retrying,

- `gh release delete v<version> --cleanup-tag` (delete the draft and the tag on GitHub)
- `git tag -d v<version>` (delete the local tag)

## 4. Try the packages

Checklist to validate the release before publishing:

- [ ] Create a backup if testing with the live database
- [ ] Desktop app installs and starts on Windows,
- [ ] Linux server package installs and starts.
- [ ] About screens show the new version and a build stamp of
  `v<version>`without a trailing commit count or `-dirty`.
- [ ] An existing database from the previous release upgrades and appears intact.
- [ ] A phone with the app installed updates.
- [ ] Changes sync between the phone and the server

## 5. Publish

Change the draft to be public. **Check Now** in About, on a server still running the previous release, should
then show the new one.
