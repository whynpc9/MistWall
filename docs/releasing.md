# Publishing MistWall

1. Update `version` (X.Y.Z) and increase `build_number` in [script/version.sh](../script/version.sh). These supply both Info.plist version fields. Write `docs/releases/vX.Y.Z.md` in English and Chinese. Include requirements, signing status, the exact DMG name, verification instructions and any breaking changes. See [v0.3.0](releases/v0.3.0.md).
2. On Apple Silicon with Xcode 26.2 or newer, run `./script/release.sh package`. This runs Swift tests, builds the app, creates and mounts the DMG, checks its contents and signature, then writes a SHA-256 sidecar in `dist/`. The connected-display integration test is opt-in. The current ad hoc signature does not provide Developer ID trust or Apple notarization.
3. Commit and push the reviewed changes to `master`. To rehearse on GitHub, manually run **Actions → Release → Run workflow** on that commit. Download the Actions artifact to inspect the DMG. A manual run never publishes.
4. From a clean checkout at the tip of `origin/master`, run `./script/release.sh tag`. This creates an annotated tag with the release notes and pushes only that tag. The [workflow](../.github/workflows/release.yml) checks the tag against the version, repeats packaging on macOS, then publishes the notes, DMG and checksum on GitHub. Only the publish job gets write access.
5. Confirm [latest](https://github.com/whynpc9/MistWall/releases/latest) resolves to the new release. Download both assets to an empty directory and run `shasum -a 256 -c *.dmg.sha256`. Check that the image opens and contains the app, Applications shortcut and licenses.

For a transient CI failure, rerun failed jobs on the same tag. If upload left an unpublished draft, inspect it before retrying. Never move a published tag or replace published assets. Make a new patch release for corrections. If the tag push failed, check the local tag target and remote tags before retrying `git push origin refs/tags/vX.Y.Z`.

## Website

Select **GitHub Actions** as the Pages source. Changes to the site or its shared media on master deploy independently of releases. The download button always opens the latest GitHub Release.

To preview the website locally with FFmpeg and WebP tools installed, run `./script/build_site.sh` and open `dist/site/index.html`. The site uses smaller previews and links to the original screenshots.
