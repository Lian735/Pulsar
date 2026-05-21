# Pulsar Release Checklist

## Versioning

Use the same version across Xcode, Git tags, and release filenames.

- `MARKETING_VERSION`: user-facing version, for example `1.1.0`
- `CURRENT_PROJECT_VERSION`: build number, increment for every release, for example `9`
- Git tag: `v1.1.0`
- Release asset: `Pulsar_1.1.0.dmg`

Keep `PRODUCT_BUNDLE_IDENTIFIER` stable. Current bundle identifier:

```text
moysoft.Pulsar
```

Changing it again will make Sparkle updates unreliable for existing installs.

## Build And Export

1. In Xcode, select `Any Mac` or `My Mac`.
2. Set `MARKETING_VERSION` and increment `CURRENT_PROJECT_VERSION`.
3. Choose `Product > Archive`.
4. In Organizer, use `Distribute App`.
5. Choose `Developer ID` for outside-the-App-Store distribution.
6. Sign with the Developer ID Application certificate for the active team.
7. Let Xcode notarize the exported app if offered.
8. Create the final DMG, for example `Pulsar_1.1.0.dmg`.

## Sparkle Appcast

Sparkle is configured in `Config/Pulsar-Info.plist` and reads:

```text
https://raw.githubusercontent.com/Lian735/Pulsar/main/appcast.xml
```

After creating the final DMG, place it in a temporary release folder and run:

```sh
/Users/lian/Library/Developer/Xcode/DerivedData/Pulsar-ghkqvielwrmsbzcetiezozrnjvka/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast \
  --download-url-prefix "https://github.com/Lian735/Pulsar/releases/download/v1.1.0/" \
  /path/to/release-folder
```

Copy the generated `appcast.xml` back to the repository root, commit it, and push it to `main`.

Then create the GitHub release for the matching tag and upload the same DMG.

## Validation

Before pushing a release commit:

```sh
xcodebuild -project Pulsar.xcodeproj -scheme Pulsar -configuration Release build
xcodebuild -project Pulsar.xcodeproj -scheme Pulsar test
plutil -lint Config/Pulsar-Info.plist
xmllint --noout appcast.xml
```
