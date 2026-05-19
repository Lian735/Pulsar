# Pulsar AE Marker Sync

CEP panel for applying Pulsar beat markers in After Effects.

## Install for manual testing

1. Copy `PulsarAEMarkerSync` to:
   `~/Library/Application Support/Adobe/CEP/extensions/`
2. If unsigned CEP extensions are blocked, enable debug loading once:
   `defaults write com.adobe.CSXS.11 PlayerDebugMode 1`
   `defaults write com.adobe.CSXS.12 PlayerDebugMode 1`
   `defaults write com.adobe.CSXS.13 PlayerDebugMode 1`
3. Restart After Effects.
4. Open `Window > Extensions > Pulsar Beat Sync`.
5. In Pulsar, press `Sync`, then press `Apply Markers` in the panel.

Pulsar writes the sync package to:
`~/Documents/Pulsar/After Effects Sync/pulsar-sync.json`

When `Add Audio` is enabled in Pulsar, Pulsar also writes the current preview mix to:
`~/Documents/Pulsar/After Effects Sync/pulsar-preview.wav`

The After Effects panel imports that WAV and places or refreshes it as the `Pulsar Preview Audio` layer in the target comp.
