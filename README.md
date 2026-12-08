# ArmPlay for iPhone

The iPhone version of ArmPlay (native Swift / SwiftUI). Built without a Mac: Codemagic's cloud Macs build it, and it reaches the phone
through TestFlight (App Store route) or as an unsigned .ipa to install with SideStore / AltStore.

## Build without a Mac
1. **App Store Connect:** register bundle ID `com.armplay.ios` (Developer > Identifiers), then create the app. Put its Apple ID in `APP_STORE_APPLE_ID` in `codemagic.yaml`.
2. **Codemagic:** add this repo, and the App Store Connect key (Integrations). The name must match `integrations.app_store_connect` in `codemagic.yaml`.
3. Push to `main` -> TestFlight. Push to branch `sideload` -> an unsigned `ArmPlay-unsigned.ipa` (artifacts), install it with SideStore.
4. No Xcode project is stored: `project.yml` + XcodeGen makes it on the build Mac.

## Troubleshooting without a Mac
- Build errors: the Codemagic build log (and `xcodebuild.log` artifact).
- On the phone: the **Log** tab (share button) and `emulator-log.txt` in the Files app (ArmPlay folder).
- Crashes: TestFlight > Crashes in App Store Connect.

## Rules for the cores
- Cores are linked into the app, never downloaded (App Store rule 2.5.2).
- No JIT unless `Device.jitAvailable` (a debugger or SideStore's JIT enabler is attached).
- Licences: the cores are GPL. Whether the App Store can carry them is unresolved; see the notes in ArmPlay's project doc.

## Plan
1. Pipeline + log screen (this).
2. One easy core end to end (game file -> picture, sound, controller) to prove the path.
3. Dolphin as an interpreter-only core, to get a real speed number (tail-call threaded interpreter, fused instructions, NEON paired-singles, Mach fastmem, MoltenVK).
4. The ArmPlay screens (mockups first), then the other cores: NES/SNES/GBA/N64/DS/PSX/PSP first; 3DS and Wii U are tryouts.
