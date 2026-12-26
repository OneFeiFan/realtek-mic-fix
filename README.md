# Realtek Mic Fix

**[简体中文](README.zh-CN.md)** · [Download the Windows ZIP](https://github.com/OneFeiFan/realtek-mic-fix/releases/latest/download/realtek-mic-fix-windows.zip) · [Technical guide](docs/how-it-works.md)

If the built-in microphone on your **ASUS ROG Zephyrus G15 GA503RM** works in a browser but Discord Desktop gets silence or hiss, start with **`Check.cmd`**. It reads the device and channel map without opening the microphone.

On the laptop we tested, speech was on inputs 3 and 4. An app taking the first two raw channels received mostly noise. This tool measures all four inputs, then uses the two carrying your voice to update the local Fortemedia channel map.

**Tested on one GA503RM running 64-bit Windows 11 with Realtek ALC285 and Fortemedia.** Other laptops can use the same codec with different wiring. If the hardware or file checks fail, stop there. This is an independent project.

## Start with a read-only check

1. [Download the release ZIP](https://github.com/OneFeiFan/realtek-mic-fix/releases/latest/download/realtek-mic-fix-windows.zip) and extract the whole folder to a writable local directory. Keep the `files` folder next to the launchers. The tool uses the built-in 64-bit Windows PowerShell 5.1 and compiles the C# probe locally.
2. Double-click **`Check.cmd`**. Look for Realtek ALC285, four-channel 48 kHz input and Fortemedia. A count such as `28/28` means the map is enabled. It cannot tell you whether those inputs carry speech.
3. End calls and pause media. Open **`Detect.cmd`** and press Enter when ready. Stay quiet for 3 seconds, then speak normally for 5 seconds. Repeat once. The tool shows both rounds and previews any changes. Audio stays in memory and is never saved or uploaded.

| Result | Next step |
| --- | --- |
| All 28 profiles match | Leave the file alone. Check the app settings below. |
| Both rounds agree and some profiles need changes | If you still hear silence or hiss, run `Repair.cmd`. |
| No clear pair or inconsistent rounds | Move away from other speakers, reduce background noise and retry detection. No fallback pair is assumed. |
| Unsupported device, format or profile layout | Keep the existing file. [Check the compatibility details](docs/how-it-works.md). |

## Repair and verify

**Saving the map briefly interrupts system audio.** Finish driver updates and any requested restart first. Close voice apps. Double-click **`Repair.cmd`** and repeat the two rounds. You can go straight to this launcher if the problem returns after a driver update. It always measures again.

If a change is needed, approve the Windows administrator prompt. The script backs up the current calibration in `Backups`, verifies the replacement and restarts the audio services. Keep that folder with the tool for [recovery](docs/how-it-works.md#recovery).

In Windows, set microphone audio enhancements to **Device Default Effects**. In Discord, select the built-in Realtek input, choose **Custom** with **Krisp**, and turn **Bypass System Audio Input Processing** off. Reopen Discord and use **Mic Test**. Listen for a complete sentence. Meter movement alone can be noise.

**To undo**, close voice apps, open **`Undo.cmd`** and type `YES`. Only a verified backup matching the current file can be restored. The download contains no OEM calibration, driver binaries or recordings.

## Project

[How it works and what was tested](docs/how-it-works.md) · [Contributing and offline tests](CONTRIBUTING.md) · [Report an issue](https://github.com/OneFeiFan/realtek-mic-fix/issues) · [MIT license](LICENSE)
