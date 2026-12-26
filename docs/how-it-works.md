# How channel detection and repair work

[简体中文](how-it-works.zh-CN.md) · [Back to setup](../README.md)

The same array can sound different across applications. On the tested GA503RM, the built-in input exposed four channels. The raw pair used by Discord Desktop contained almost no speech. The Fortemedia processor could select the voice channels, but an application that requested raw input skipped that processing. Both the channel map and the application's capture mode mattered.

## Compatibility checks

The script looks for exactly one matching device and one active microphone array. The driver version numbers below describe the test setup. A version number alone never authorizes a write.

| Item | Expected value |
| --- | --- |
| Codec | `HDAUDIO\FUNC_01&VEN_10EC&DEV_0285&SUBSYS_10431C52` with `IntcAzAudAddService` |
| Endpoint | Realtek `rtmicarwave` capture endpoint, four channels, 48 kHz, unassigned channel mask |
| Raw stream | WASAPI shared mode, communications category, RAW, four-channel float32 |
| Processing | Fortemedia mode effect `{70306EF0-7851-11DC-8314-0800200C9A66}` and `FMAPOService` |
| Calibration | `%SystemRoot%\System32\drivers\SAMSfpa_10431C5210EC0285.dat` |

The probe opens this endpoint even if a USB or virtual input is the default. Turning off Windows microphone enhancements may keep the audio processor from using the map. The script leaves enhancement settings, default devices, driver binaries and application preferences alone.

## What two rounds establish

Each round lasts about eight seconds. The first second of each prompt is discarded, leaving two seconds of background and four seconds of speech. [VoiceProbe.cs](../files/VoiceProbe.cs) processes 40 ms frames locally. It rejects DC offset, averages six input samples at a time and checks for periodic waveforms with more structure than a single tone. It retains frame statistics and clears sample buffers.

The display uses the 75th percentile of quiet levels and the 85th percentile of speech levels. A candidate must have at least 10 voiced frames above the higher of −64 dB and the background level plus 9 dB. The level must vary during speech. Both channels must also agree in timing, level and polarity. A strong third candidate, clipping, an interrupted stream or disagreement between rounds stops the repair.

This is a signal heuristic. It cannot identify the speaker, interpret words or infer physical left and right. Nearby speech and playback can mislead it. Numbers are relative digital levels, not sound pressure measurements.

## What changes on disk

[ChannelMap.ps1](../files/ChannelMap.ps1) reads the little-endian header `0x9182DA6C, 0` and 28 profiles. Each profile has a 32-bit count followed by 16-bit key/value pairs. The parser requires exactly one `0x149` per profile and consumes the entire file.

- Set bit 8 of `0x149`. Preserve its other bits.
- Store zero-based source indices in `0x180` and `0x181`. For example, measured inputs 1 and 3 become `0, 2`. The terminator is `0x182 = 0xffff`.
- Add three entries and adjust the count only if the whole table is absent. Keep an existing table's order when it selects the same pair. Otherwise use ascending input numbers.
- Reparse the output and compare every original entry byte for byte, allowing only the designated flag and index changes. Unrelated duplicates remain in order.

Partial tables, inconsistent profile routes and unknown layouts stop the operation. If every profile already matches, the script skips elevation, file writes and service restarts.

## Recovery

[MicFix.ps1](../files/MicFix.ps1) checks the endpoint and source and target hashes across elevation. It verifies a timestamped backup in `Backups`, stages the new file beside the target and replaces it. It checks the installed hash before restarting the audio services.

- **Sound disappeared after a write.** Save work and restart Windows if the script reports that a service did not recover. If the result is worse, end calls and run `Undo.cmd` from the folder used for that repair.
- **Undo cannot find a match.** Keep the original backup names. The tool checks the backup hash, replays the mapping in memory and requires the full result hash to match the installed file. A fresh ZIP cannot recover a lost backup. Do not copy a calibration file from another machine.
- **The map matches but Discord is silent.** Confirm the input device and the processing settings in the [setup guide](../README.md). A raw capture bypasses the map. A successful file check cannot guarantee audible playback.

## Evidence and limits

One ASUS GA503RM running Windows 11 with Realtek `6.0.9876.1` and Fortemedia `12.1.6003.6214` was tested. The two live rounds detected inputs 3 and 4. They produced 53 and 54 voiced frames per selected channel respectively, and zero on the first pair. All 28 profiles already matched during this check. Clear Discord playback had been confirmed with this mapping and system processing enabled.

[Offline tests](../CONTRIBUTING.md) cover all six pairs and file operations on synthetic data. The public package was checked in read-only mode. No new live driver write was performed for publication. Other devices, future driver semantics and other applications remain unverified.
