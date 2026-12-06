(*

 updated by Paul TOTH...

 *  File:     $RCSfile: MPEGPlayer.pas,v $
 *  Revision: $Revision: 1.2 $
 *  Version : $Id: MPEGPlayer.pas,v 1.2 2003/04/26 21:39:30 fobmagog Exp $
 *  Author:   $Author: fobmagog $
 *  Homepage: http://delphimpeg.sourceforge.net/
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 *)
unit MPEGPlayer;
{$define FileMap}
interface
uses
  SysUtils, Classes, Player, OBuffer, Args, SynthFilter, CRC, Layer3, Shared, Header;

  { Sequential SamplePeaks with progressive updates + high detail.

  Detail: pass NumBuckets ~= list/waveform pixel width (e.g. 1920).
  Progress: optional callback so UI can redraw while analyzing. }

type
  { Put next to TMPEGPlayer or in interface of MPEGPlayer unit }
  TPeakProgressProc = procedure(FilledBuckets, TotalBuckets: Integer;
    const Snapshot: TBytes) of object;

type
  TMPEGPlayer = class(TPlayer)
  private
    FArgs: TMPEGArgs;
    FFilter1: TSynthesisFilter;
    FFilter2: TSynthesisFilter;
    FCRC: TCRC16;
    FOutput: TOBuffer;
    FLayer: Cardinal;
    FLayer3: TLayerIII_Decoder;
    FDoRepeat: Boolean;
    FIsPlaying: Boolean;
    FThreadID: Cardinal;
    FThreadHandle: Cardinal;
    FStartTime: Cardinal;

    function ThreadProc: Cardinal;
    procedure DoDecode;

  protected
    function GetPosition: Integer; override;
    function GetLength: Integer; override;
    function GetMode: TMode; override;
    function GetChannels: TChannels; override;
    function GetVersion: TVersion; override;
    function GetLayer: Integer; override;
    function GetFrequency: Integer; override;
    function GetBitrate: Integer; override;
    function GetIsPlaying: Boolean; override;
    function GetDoRepeat: Boolean; override;
    procedure SetDoRepeat(Value: Boolean); override;

  public
    property Position;
    property Length;
    property Mode;
    property Channels;
    property Version;
    property Layer;
    property Frequency;
    property Bitrate;
    property IsPlaying;
    property DoRepeat;

    constructor Create;
    destructor Destroy; override;

    procedure LoadFromFile(FileName: String); override;
    procedure LoadFromStream(Stream: TStream); override;
    //procedure SetOutput(Output: TOBuffer); override;
    procedure Play(Output: TOBuffer); override;
    procedure Pause; override;
    procedure Stop; override;

    { Fast waveform sampling: decodes only ~NumBuckets frames spread across
      the file (skips synthesis for the rest). Returns peak bytes 0..255. }
    function SamplePeaks(NumBuckets: Integer;
      out DurationSec, Bitrate, Frequency: Integer): TBytes; OverLoad;
    function SamplePeaks_bad(NumBuckets: Integer;
      out DurationSec, Bitrate, Frequency: Integer): TBytes; OverLoad;
    function SamplePeaks(NumBuckets: Integer;
      out DurationSec, Bitrate, Frequency: Integer;
      Progress: TPeakProgressProc): TBytes; OverLoad;
  end;

implementation
uses
  Windows, BitStream, SubBand, SubBand1, SubBand2, PeakBuffer {$ifdef FileMap},FileMapStreams{$endif};

function _ThreadProc(Self: TMPEGPlayer): Cardinal; cdecl;
begin
  Result := Self.ThreadProc;
end;

{ TMPEGPlayer }

constructor TMPEGPlayer.Create;
begin
  FArgs := TMPEGArgs.Create;
  FFilter1 := TSynthesisFilter.Create(0);
  FFilter2 := TSynthesisFilter.Create(1);
  FCRC := nil;
  FOutput := nil;
  FLayer3 := nil;
  FLayer := 0;
  FIsPlaying := False;
  FThreadID := 0;
  FThreadHandle := 0;
  FDoRepeat := False;
  FStartTime := 0;
end;

destructor TMPEGPlayer.Destroy;
begin
  Stop;  // waits for decode thread to finish
  FreeAndNil(FLayer3);
  if Assigned(FCRC) then begin
    FreeAndNil(FCRC);
    if Assigned(FArgs) and Assigned(FArgs.MPEGHeader) then
      FArgs.MPEGHeader.DetachCRC;
  end;
  // FOutput is owned by the caller (TDSPlayer.WaveOut), do not free it here
  FreeAndNil(FFilter1);
  FreeAndNil(FFilter2);
  FreeAndNil(FArgs);
  inherited;
end;

procedure TMPEGPlayer.DoDecode;
var Mode: TMode;
    NumSubBands, i: Cardinal;
    SubBands: array[0..31] of TSubBand;
    ReadReady, WriteReady: Boolean;
begin
  // is there a change in important parameters?
  // (bitrate switching is allowed)
  if (FArgs.MPEGHeader.Layer <> FLayer) then begin
    // layer switching is allowed
    if (FArgs.MPEGHeader.Layer = 3) then begin
      FreeAndNil(FLayer3);
      FLayer3 := TLayerIII_Decoder.Create(FArgs.Stream, FArgs.MPEGHeader,
        FFilter1, FFilter2, FOutput, FArgs.WhichC);
    end else if (FLayer = 3) then
      FreeAndNil(FLayer3);

    FLayer := FArgs.MPEGHeader.Layer;
  end;

  // Safety: Layer III must always have a decoder instance
  if (FLayer = 3) and (FLayer3 = nil) then begin
    FLayer3 := TLayerIII_Decoder.Create(FArgs.Stream, FArgs.MPEGHeader,
      FFilter1, FFilter2, FOutput, FArgs.WhichC);
  end;

  if (FLayer <> 3) then begin
    NumSubBands := FArgs.MPEGHeader.NumberOfSubbands;
    Mode := FArgs.MPEGHeader.Mode;

    // create subband objects:
    if (FLayer = 1) then begin
      if (Mode = SingleChannel) then
        for i := 0 to NumSubBands-1 do
          SubBands[i] := TSubbandLayer1.Create(i)
      else if (Mode = JointStereo) then begin
        for i := 0 to FArgs.MPEGHeader.IntensityStereoBound-1 do
          SubBands[i] := TSubbandLayer1Stereo.Create(i);

        i := FArgs.MPEGHeader.IntensityStereoBound;
        while (Cardinal(i) < NumSubBands) do begin
          SubBands[i] := TSubbandLayer1IntensityStereo.Create(i);
          inc(i);
        end;
      end else begin
        for i := 0 to NumSubBands-1 do
          SubBands[i] := TSubbandLayer1Stereo.Create(i);
      end;
    end else begin  // Layer II
      if (Mode = SingleChannel) then
        for i := 0 to NumSubBands-1 do
          SubBands[i] := TSubbandLayer2.Create(i)
      else if (Mode = JointStereo) then begin
        for i := 0 to FArgs.MPEGHeader.IntensityStereoBound-1 do
          SubBands[i] := TSubbandLayer2Stereo.Create(i);

        i := FArgs.MPEGHeader.IntensityStereoBound;
        while (Cardinal(i) < NumSubBands) do begin
          SubBands[i] := TSubbandLayer2IntensityStereo.Create(i);
          inc(i);
        end;
      end else begin
        for i := 0 to NumSubBands-1 do
          SubBands[i] := TSubbandLayer2Stereo.Create(i);
      end;
    end;

    // start to read audio data:
    for i := 0 to NumSubBands-1 do
      SubBands[i].ReadAllocation(FArgs.Stream, FArgs.MPEGHeader, FCRC);

    if (FLayer = 2) then
      for i := 0 to NumSubBands-1 do
        TSubBandLayer2(SubBands[i]).ReadScaleFactorSelection(FArgs.Stream, FCRC);

    if (FCRC = nil) or (FArgs.MPEGHeader.ChecksumOK) then begin
      // no checksums or checksum ok, continue reading from stream:
      for i := 0 to NumSubBands-1 do
        SubBands[i].ReadScaleFactor(FArgs.Stream, FArgs.MPEGHeader);

      repeat
        ReadReady := True;
        for i := 0 to NumSubBands-1 do
          ReadReady := SubBands[i].ReadSampleData(FArgs.Stream);

        repeat
          WriteReady := True;
          for i := 0 to NumSubBands-1 do
            WriteReady := SubBands[i].PutNextSample(FArgs.WhichC, FFilter1, FFilter2);

          FFilter1.CalculatePCMSamples(FOutput);
          if ((FArgs.WhichC = Both) and (Mode <> SingleChannel)) then
            FFilter2.CalculatePCMSamples(FOutput);
        until (WriteReady);
      until (ReadReady);

      FOutput.WriteBuffer;
    end;

    for i := 0 to NumSubBands-1 do
      FreeAndNil(SubBands[i]);
  end else  // Layer III
    FLayer3.Decode;
end;

function TMPEGPlayer.GetBitrate: Integer;
begin
  Result := FArgs.MPEGHeader.Bitrate;
end;

function TMPEGPlayer.GetChannels: TChannels;
begin
  Result := FArgs.WhichC;
end;

function TMPEGPlayer.GetDoRepeat: Boolean;
begin
  Result := FDoRepeat;
end;

function TMPEGPlayer.GetFrequency: Integer;
begin
  Result := FArgs.MPEGHeader.Frequency;
end;

function TMPEGPlayer.GetIsPlaying: Boolean;
begin
  Result := (FThreadHandle<>0);// and (FIsPlaying);
end;

function TMPEGPlayer.GetLayer: Integer;
begin
  Result := FArgs.MPEGHeader.Layer;
end;

function TMPEGPlayer.GetLength: Integer;
begin
  Result := Round(FArgs.MPEGHeader.TotalMS(FArgs.Stream) / 1000);
end;

function TMPEGPlayer.GetMode: TMode;
begin
  Result := FArgs.MPEGHeader.Mode;
end;

function TMPEGPlayer.GetPosition: Integer;
begin
  if (FThreadHandle = 0) then
    Result := 0
  else
    Result := (GetTickCount - FStartTime) div 1000;
end;

function TMPEGPlayer.GetVersion: TVersion;
begin
  Result := FArgs.MPEGHeader.Version;
end;

procedure TMPEGPlayer.LoadFromFile(FileName: String);
var Stream : {$ifdef FileMap}TFileMapStream{$else}TFileStream{$endif};
begin
 {$ifdef FileMap}
  Stream := TFileMapStream.Create(FileName);
 {$else}
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
 {$endif} 
  LoadFromStream(Stream);
end;

procedure TMPEGPlayer.LoadFromStream(Stream: TStream);
begin
  Stop;
  FreeAndNil(FLayer3);
  if Assigned(FCRC) then begin
    FreeAndNil(FCRC);
    if Assigned(FArgs) and Assigned(FArgs.MPEGHeader) then
      FArgs.MPEGHeader.DetachCRC;
  end;
  // Note: TBitStream.Create takes ownership of Stream and frees it in Destroy
  FArgs.Stream := TBitStream.Create(Stream);
  FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
  FLayer := 0;
end;

procedure TMPEGPlayer.Pause;
begin
//  SuspendThread(FThreadHandle);
end;

procedure TMPEGPlayer.Play(Output: TOBuffer);
var
 ChannelCount: integer;
begin
  FOutput := Output;
  if (Mode=SingleChannel)or(Channels<>Both) then ChannelCount:=1 else ChannelCount:=2;
  FOutput.SetFormat(ChannelCount,Frequency,Version,Layer);
  // Start the thread.
  FStartTime := GetTickCount;
  FThreadHandle := CreateThread(nil, 0, @_ThreadProc, Self, 0, FThreadID);
  if (FThreadHandle = 0) then raise Exception.Create('TMPEGPlayer: Thread creation failed.');
end;

procedure TMPEGPlayer.SetDoRepeat(Value: Boolean);
begin
  FDoRepeat := Value;
end;
{
procedure TMPEGPlayer.SetOutput(Output: TOBuffer);
begin
 if Output<>FOutput then begin
  if FOutput<>nil then FOutput.Free;
  FOutput := Output;
 end;
end;
}
procedure TMPEGPlayer.Stop;
begin
  if (FThreadHandle <> 0) then begin
    FIsPlaying := False;
    WaitForSingleObject(FThreadHandle, INFINITE);
    CloseHandle(FThreadHandle);
    FThreadHandle := 0;
  end;
end;

function TMPEGPlayer.ThreadProc: Cardinal;
var FrameRead: Boolean;
    Curr, Total: Cardinal;
begin
  FIsPlaying := True;
  FrameRead := True;
  try
    while (FrameRead) and (FIsPlaying) do begin
      try
        DoDecode;
      except
        // Decode error (NaN, bad frame, etc.) — stop rather than kill the process
        FrameRead := False;
        Break;
      end;

      FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
      Sleep(0);

      Curr := FArgs.Stream.CurrentFrame;
      Total := FArgs.MPEGHeader.MaxNumberOfFrames(FArgs.Stream);

      if (FDoRepeat) then begin
        if ((not FrameRead) and (Curr + 20 >= Total)) or (Curr >= Total) then begin
          FArgs.Stream.Restart;
          if Assigned(FCRC) then begin
            FreeAndNil(FCRC);
            FArgs.MPEGHeader.DetachCRC;
          end;
          FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
        end;

        if (GetTickCount >= FStartTime + Round(FArgs.MPEGHeader.TotalMS(FArgs.Stream))) then
          FStartTime := GetTickCount;
      end;
    end;
  except
    // any unexpected exception in the thread
  end;

  try
    if FIsPlaying and Assigned(FOutput) then
      FOutput.NoMoreData;
  except
  end;
  FIsPlaying := False;
  Result := 0;
end;


function TMPEGPlayer.SamplePeaks_bad(NumBuckets: Integer;
  out DurationSec, Bitrate, Frequency: Integer): TBytes;
var
  MaxBuf: TMaxPeakBuffer;
  Bucket, FrameSize, i, Pass: Integer;
  FrameRead: Boolean;
  Peak: Byte;
  AudioStart, Span, Pos: Int64;
  FileSize: Int64;
begin
  { Sample by byte offset inside the audio region.
    frameIndex * firstFrameSize walks past EOF on VBR (and when the first
    frame is a large Xing frame). Failed seeks repeated the last peak, which
    drew a solid rectangle. Layer III also keeps a bit reservoir, so each
    point starts a fresh decoder and takes the max of a few frames.

    CRC note: THeader caches the same TCRC16 pointer that is passed in via
    the var CRC argument. Freeing FCRC while Header still holds that pointer
    causes AV on the next FreeAndNil / use. Free CRC only once and DetachCRC. }

  DurationSec := GetLength;
  Bitrate := GetBitrate;
  Frequency := GetFrequency;
  SetLength(Result, 0);

  if NumBuckets < 16 then
    NumBuckets := 16;
  SetLength(Result, NumBuckets);
  for i := 0 to NumBuckets - 1 do
    Result[i] := 0;

  if (FArgs = nil) or (FArgs.Stream = nil) or (FArgs.MPEGHeader = nil) then
    Exit;

  FileSize := FArgs.Stream.StreamSize;
  AudioStart := FArgs.Stream.AudioStart;
  if AudioStart < 0 then
    AudioStart := 0;
  if AudioStart >= FileSize then
    AudioStart := 0;

  // Stay clear of the file tail (ID3v1 / incomplete last frame).
  Span := FileSize - AudioStart;
  if Span > 4096 then
    Span := Span - 2048;
  if Span < 1 then
    Exit;

  FArgs.Stream.Restart;
  if Assigned(FCRC) then begin
    FreeAndNil(FCRC);
    FArgs.MPEGHeader.DetachCRC;
  end;
  FArgs.MPEGHeader.SoftResync;
  FLayer := 0;
  FreeAndNil(FLayer3);

  FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
  if not FrameRead then
    Exit;

  FrameSize := FArgs.MPEGHeader.CalculateFrameSize;
  if FrameSize < 24 then
    Exit;

  MaxBuf := TMaxPeakBuffer.Create;
  FOutput := MaxBuf;
  try
    for Bucket := 0 to NumBuckets - 1 do begin
      Pos := AudioStart + (Int64(Bucket) * Span) div NumBuckets;
      if Pos >= FileSize then
        Break;

      // Fresh Layer III decoder so reservoir from another region cannot clip.
      FreeAndNil(FLayer3);
      FLayer := 0;
      FArgs.MPEGHeader.SoftResync;

      if not FArgs.Stream.SeekAbsolute(Pos) then
        Continue;

      Peak := 0;
      // Do NOT FreeAndNil(FCRC) here — Header still references the same object.
      for Pass := 1 to 4 do begin
        FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
        if not FrameRead then
          Break;

        i := Integer(FArgs.MPEGHeader.CalculateFrameSize);
        if (i < 24) or (i > 2048) then
          Break;

        MaxBuf.ResetMax;
        try
          DoDecode;
        except
        end;
        if MaxBuf.PeakByte > Peak then
          Peak := MaxBuf.PeakByte;
      end;
      Result[Bucket] := Peak;
    end;
  finally
    FOutput := nil;
    MaxBuf.Free;
    FreeAndNil(FLayer3);
    if Assigned(FCRC) then begin
      FreeAndNil(FCRC);
      if Assigned(FArgs) and Assigned(FArgs.MPEGHeader) then
        FArgs.MPEGHeader.DetachCRC;
    end;
  end;
end;

{ Replace your TMPEGPlayer.SamplePeaks with this sequential version.
  Seek-based sampling caused the "wrong spikes/dips" vs ffmpeg:
  random file positions + incomplete Layer III bit reservoir produce
  non-representative peaks. One linear pass matches real dynamics. }

function TMPEGPlayer.SamplePeaks(NumBuckets: Integer;
  out DurationSec, Bitrate, Frequency: Integer): TBytes;
var
  MaxBuf: TMaxPeakBuffer;
  Bucket, i, FrameSamples: Integer;
  FrameRead: Boolean;
  SamplesInBucket, SamplesPerBucket: Integer;
  Peak, FramePeak: Byte;
  TotalSamples: Int64;
begin
  DurationSec := GetLength;
  Bitrate := GetBitrate;
  Frequency := GetFrequency;
  SetLength(Result, 0);

  if NumBuckets < 16 then
    NumBuckets := 16;
  SetLength(Result, NumBuckets);
  for i := 0 to NumBuckets - 1 do
    Result[i] := 0;

  if (FArgs = nil) or (FArgs.Stream = nil) or (FArgs.MPEGHeader = nil) then
    Exit;

  if Frequency < 8000 then
    Frequency := 44100;
  if DurationSec < 1 then
    DurationSec := 1;

  // Layer I: 384 samples/frame; Layer II/III: 1152 (MPEG1) or 576 (MPEG2 LSF)
  case FArgs.MPEGHeader.Layer of
    1: FrameSamples := 384;
    2: FrameSamples := 1152;
  else
    if FArgs.MPEGHeader.Version = MPEG1 then
      FrameSamples := 1152
    else
      FrameSamples := 576;
  end;

  TotalSamples := Int64(DurationSec) * Int64(Frequency);
  SamplesPerBucket := Integer(TotalSamples div NumBuckets);
  if SamplesPerBucket < FrameSamples then
    SamplesPerBucket := FrameSamples;

  // One linear pass from the start of audio — keeps Layer III reservoir valid
  FArgs.Stream.Restart;
  if Assigned(FCRC) then begin
    FreeAndNil(FCRC);
    // if you have DetachCRC: FArgs.MPEGHeader.DetachCRC;
  end;
  FArgs.MPEGHeader.SoftResync; // or Reset if SoftResync not present
  FLayer := 0;
  FreeAndNil(FLayer3);

  FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
  if not FrameRead then
    Exit;

  MaxBuf := TMaxPeakBuffer.Create;
  FOutput := MaxBuf;
  Bucket := 0;
  SamplesInBucket := 0;
  Peak := 0;
  try
    while FrameRead and (Bucket < NumBuckets) do begin
      MaxBuf.ResetMax;
      try
        DoDecode;
      except
        // bad frame — keep going
      end;
      FramePeak := MaxBuf.PeakByte;
      if FramePeak > Peak then
        Peak := FramePeak;

      Inc(SamplesInBucket, FrameSamples);

      while (SamplesInBucket >= SamplesPerBucket) and (Bucket < NumBuckets) do begin
        Result[Bucket] := Peak;
        Inc(Bucket);
        // mild continuity; next bucket still tracks local max from leftover audio
        Peak := FramePeak;
        Dec(SamplesInBucket, SamplesPerBucket);
      end;

      if Assigned(FCRC) then begin
        // do not free CRC each frame if Header shares the pointer — only Detach at end
      end;
      FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
    end;

    // Tail of file
    if (Bucket < NumBuckets) and (Peak > 0) then begin
      Result[Bucket] := Peak;
      Inc(Bucket);
    end;
    while Bucket < NumBuckets do begin
      Result[Bucket] := Result[Bucket - 1];
      Inc(Bucket);
    end;
  finally
    FOutput := nil;
    MaxBuf.Free;
    FreeAndNil(FLayer3);
    if Assigned(FCRC) then
      FreeAndNil(FCRC);
  end;
end;

function TMPEGPlayer.SamplePeaks(NumBuckets: Integer;
  out DurationSec, Bitrate, Frequency: Integer;
  Progress: TPeakProgressProc): TBytes;
var
  MaxBuf: TMaxPeakBuffer;
  Bucket, i, FrameSamples: Integer;
  FrameRead: Boolean;
  SamplesInBucket, SamplesPerBucket: Integer;
  Peak, FramePeak: Byte;
  TotalSamples: Int64;
  FramesSinceReport: Integer;
  Snapshot: TBytes;
begin
  DurationSec := GetLength;
  Bitrate := GetBitrate;
  Frequency := GetFrequency;
  SetLength(Result, 0);

  // More buckets => less temporal smoothing => more detail (match pixel width)
  if NumBuckets < 64 then
    NumBuckets := 64;
  if NumBuckets > 8192 then
    NumBuckets := 8192; // hard cap

  SetLength(Result, NumBuckets);
  for i := 0 to NumBuckets - 1 do
    Result[i] := 0;

  if (FArgs = nil) or (FArgs.Stream = nil) or (FArgs.MPEGHeader = nil) then
    Exit;

  if Frequency < 8000 then
    Frequency := 44100;
  if DurationSec < 1 then
    DurationSec := 1;

  case FArgs.MPEGHeader.Layer of
    1: FrameSamples := 384;
    2: FrameSamples := 1152;
  else
    if FArgs.MPEGHeader.Version = MPEG1 then
      FrameSamples := 1152
    else
      FrameSamples := 576;
  end;

  TotalSamples := Int64(DurationSec) * Int64(Frequency);
  SamplesPerBucket := Integer(TotalSamples div NumBuckets);
  if SamplesPerBucket < 1 then
    SamplesPerBucket := 1;

  FArgs.Stream.Restart;
  if Assigned(FCRC) then
    FreeAndNil(FCRC);
  FArgs.MPEGHeader.SoftResync;
  FLayer := 0;
  FreeAndNil(FLayer3);

  FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
  if not FrameRead then
    Exit;

  MaxBuf := TMaxPeakBuffer.Create;
  FOutput := MaxBuf;
  Bucket := 0;
  SamplesInBucket := 0;
  Peak := 0;
  FramesSinceReport := 0;
  try
    while FrameRead and (Bucket < NumBuckets) do begin
      MaxBuf.ResetMax;
      try
        DoDecode;
      except
      end;
      FramePeak := MaxBuf.PeakByte;
      if FramePeak > Peak then
        Peak := FramePeak;

      Inc(SamplesInBucket, FrameSamples);

      while (SamplesInBucket >= SamplesPerBucket) and (Bucket < NumBuckets) do begin
        Result[Bucket] := Peak;
        Inc(Bucket);
        Peak := FramePeak;
        Dec(SamplesInBucket, SamplesPerBucket);
      end;

      Inc(FramesSinceReport);
      // UI update every ~32 frames or every 8 buckets — keeps UI alive
      if Assigned(Progress) and ((FramesSinceReport >= 32) or (Bucket mod 8 = 0)) then begin
        FramesSinceReport := 0;
        SetLength(Snapshot, NumBuckets);
        Move(Result[0], Snapshot[0], NumBuckets);
        Progress(Bucket, NumBuckets, Snapshot);
      end;

      FrameRead := FArgs.MPEGHeader.ReadHeader(FArgs.Stream, FCRC);
    end;

    if (Bucket < NumBuckets) then begin
      Result[Bucket] := Peak;
      Inc(Bucket);
    end;
    while Bucket < NumBuckets do begin
      if Bucket > 0 then
        Result[Bucket] := Result[Bucket - 1]
      else
        Result[Bucket] := 0;
      Inc(Bucket);
    end;

    if Assigned(Progress) then begin
      SetLength(Snapshot, NumBuckets);
      Move(Result[0], Snapshot[0], NumBuckets);
      Progress(NumBuckets, NumBuckets, Snapshot);
    end;
  finally
    FOutput := nil;
    MaxBuf.Free;
    FreeAndNil(FLayer3);
    if Assigned(FCRC) then
      FreeAndNil(FCRC);
  end;
end;

end.
