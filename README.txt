WavePlayMP3
===========

Graphical MP3 playlist based on XPlayMP3 / DelphiMPEG decoder.

Features
--------
- Drag & drop MP3 files onto the window
- Waveform built in a BACKGROUND THREAD (UI stays responsive)
- Waveform draws PROGRESSIVELY while analyzing
- Several files can analyze in parallel
- Double-click / Space / Enter = play / stop
- Delete = remove track (cancels analysis if still running)
- Green = played region; red cursor = play position
- Navy cursor = analyze progress while building

How to build
------------
1. Open WavePlayMP3.dpr or .dproj in Delphi
2. Search path must include ..\mp3
3. Target Win32 recommended (DirectSound)
4. Compile and run

Units
-----
WavePlayMP3\wmain.pas          Main form, owner-draw list, track items
WavePlayMP3\PeakBuffer.pas     Thread-safe peak collector (TOBuffer)
WavePlayMP3\WaveAnalyzer.pas   TWaveAnalyzeJob (TThread) + Synchronize progress
WavePlayMP3\DirectSoundOut.pas Playback
mp3\*                  DelphiMPEG decoder (with prior fixes)

Notes
-----
- Analysis still takes roughly realtime CPU for the whole file, but the
  form does not freeze: peaks appear left-to-right as they are computed.
- GPL: same as DelphiMPEG / original XPlayMP3.
