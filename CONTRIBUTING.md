# Contributing

[简体中文](CONTRIBUTING.zh-CN.md) · [Setup](README.md) · [Technical guide](docs/how-it-works.md)

## Report a problem

[Open an issue](https://github.com/OneFeiFan/realtek-mic-fix/issues) with the laptop model, Windows version, audio driver versions, launcher name, and the exact message. For a detection issue, include the four rows of numbers from each round if available. Redact account names, local paths and device instance IDs. Do not attach audio, calibration files, drivers or backups.

For a new model, describe its capture format and how the raw channels behave during quiet and speech. A matching codec alone is insufficient to add a new device ID.

## Run offline tests

From the repository root on 64-bit Windows, use Windows PowerShell 5.1. These tests do not open a microphone, elevate, modify system files or restart services.

```powershell
powershell.exe -NoProfile -File .\tests\Test-AdaptiveMapping.ps1
powershell.exe -NoProfile -File .\tests\Test-VoiceDetection.ps1
```

Each command should end with `PASS` and exit with code 0. The mapping test uses temporary synthetic files, mocked device checks and simulated service calls. The voice test feeds generated samples directly to the meter.

| File | Responsibility |
| --- | --- |
| [VoiceProbe.cs](files/VoiceProbe.cs) | WASAPI capture, per-frame features and channel selection |
| [ChannelMap.ps1](files/ChannelMap.ps1) | Parse profiles, limit edits to the channel map and verify bytes |
| [MicFix.ps1](files/MicFix.ps1) | Device checks, prompts, backups, elevation and service recovery |
| [en.psd1](files/en.psd1) and [zh.psd1](files/zh.psd1) | Console messages. Keep keys and format placeholders in sync. |

The launchers follow the Windows display language, using Chinese on Chinese installations and English otherwise. To check a specific language on a supported laptop, run one of the following read-only commands.

```powershell
powershell.exe -NoProfile -File .\files\MicFix.ps1 -Action Check -Language en
powershell.exe -NoProfile -File .\files\MicFix.ps1 -Action Check -Language zh
```

Keep Windows PowerShell sources in UTF-8 with a BOM. Add synthetic regression cases for a parser or detector change. In your pull request, separate offline results from physical-device results and describe any remaining gaps.
