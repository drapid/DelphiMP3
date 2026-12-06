(*

 updated by Paul TOTH...

 *  File:     $RCSfile: Header.pas,v $
 *  Revision: $Revision: 1.2 $
 *  Version : $Id: Header.pas,v 1.2 2003/04/26 21:39:30 fobmagog Exp $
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
{$DEFINE SEEK_STOP}

unit Header;

interface
uses
  Windows, CRC, BitStream, BitReserve;

type
  TVersion         = (MPEG2_LSF, MPEG1);
  TMode            = (Stereo, JointStereo, DualChannel, SingleChannel);
  TSampleFrequency = (FourtyFourPointOne, FourtyEight, ThirtyTwo, Unknown);

const
  FREQUENCIES: array[TVersion, TSampleFrequency] of Cardinal = (
    (22050, 24000, 16000, 1),
    (44100, 48000, 32000, 1));

type
  // Class for extraction information from a frame header:
  THeader = class
  private
    FLayer: Cardinal;
    FProtectionBit: Cardinal;
    FBitrateIndex: Cardinal;
    FPaddingBit: Cardinal;
    FModeExtension: Cardinal;
    FVersion: TVersion;
    FMode: TMode;
    FSampleFrequency: TSampleFrequency;
    FNumberOfSubbands: Cardinal;
    FIntensityStereoBound: Cardinal;
    FCopyright: Boolean;
    FOriginal: Boolean;
    FInitialSync: Boolean;
    FCRC: TCRC16;
    FOffset: PCardinalArray;
    FChecksum: Cardinal;
    FFrameSize: Cardinal;
    FNumSlots: Cardinal;

    function GetFrequency: Cardinal;
    function GetChecksums: Boolean;
    function GetChecksumOK: Boolean;
    function GetPadding: Boolean;

  public
    property Version: TVersion read FVersion;
    property Layer: Cardinal read FLayer;
    property BitrateIndex: Cardinal read FBitrateIndex;
    property SampleFrequency: TSampleFrequency read FSampleFrequency;
    property Frequency: Cardinal read GetFrequency;
    property Mode: TMode read FMode;
    property Checksums: Boolean read GetChecksums;
    property Copyright: Boolean read FCopyright;
    property Original: Boolean read FOriginal;
    property ChecksumOK: Boolean read GetChecksumOK;
    // compares computed checksum with stream checksum
    property Padding: Boolean read GetPadding;
    property Slots: Cardinal read FNumSlots;
    property ModeExtension: Cardinal read FModeExtension;
    property NumberOfSubbands: Cardinal read FNumberOfSubbands;
    // returns the number of subbands in the current frame
    property IntensityStereoBound: Cardinal read FIntensityStereoBound;
    // (Layer II joint stereo only)
    // returns the number of subbands which are in stereo mode,
    // subbands above that limit are in intensity stereo mode

    constructor Create;
    destructor Destroy; override;

    procedure Reset;
    procedure SoftResync; // clear sync only — cheap, for seeking between samples
    procedure DetachCRC;  // drop cached CRC pointer (caller owns/frees the object)

    function ReadHeader(Stream: TBitStream; var CRC: TCRC16): Boolean;
    // read a 32-bit header from the bitstream

    function Bitrate: Cardinal;

    function CalculateFrameSize: Cardinal;

    // Scrolling stuff
    function StreamSeek(Stream: TBitStream; SeekPos: Cardinal): Boolean;
    function MaxNumberOfFrames(Stream: TBitStream): Integer;
    function MinNumberOfFrames(Stream: TBitStream): Integer;

    function MSPerFrame: Single;  // milliseconds per frame, for time display
    function TotalMS(Stream: TBitStream): Single;
  end;

implementation
uses
  SysUtils;

{ THeader }

const
  BITRATES: array[TVersion, 0..2, 0..15] of Cardinal = (
    ((0 {free format}, 32000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 144000, 160000, 176000, 192000 ,224000, 256000, 0),
     (0 {free format}, 8000, 16000, 24000, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 144000, 160000, 0),
     (0 {free format}, 8000, 16000, 24000, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 144000, 160000, 0)),
    ((0 {free format}, 32000, 64000, 96000, 128000, 160000, 192000, 224000, 256000, 288000, 320000, 352000, 384000, 416000, 448000, 0),
     (0 {free format}, 32000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 160000, 192000, 224000, 256000, 320000, 384000, 0),
     (0 {free format}, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 160000, 192000, 224000, 256000, 320000, 0))
    );

function THeader.Bitrate: Cardinal;
begin
  if (FLayer >= 1) and (FLayer <= 3) and (FBitrateIndex <= 15) then
    Result := BITRATES[FVersion, FLayer - 1, FBitrateIndex]
  else
    Result := 0;
end;

// calculates framesize in bytes excluding header size
function THeader.CalculateFrameSize: Cardinal;
var Val1, Val2: Cardinal;
begin
  FFrameSize := 0;
  FNumSlots := 0;
  Result := 0;
  // Layer 4 is reserved (layer bits 00). Unknown is sample-rate index 11.
  // Either indexes BITRATES[0..2] / FREQUENCIES out of range under {$R+}.
  if (FLayer < 1) or (FLayer > 3) or (FBitrateIndex > 15) or
     (FSampleFrequency = Unknown) then
    Exit;
  if FREQUENCIES[FVersion, FSampleFrequency] <= 1 then
    Exit;

  if (FLayer = 1) then begin
    FFramesize := (12 * BITRATES[FVersion, 0, FBitrateIndex]) div FREQUENCIES[FVersion, FSampleFrequency];

    if (FPaddingBit <> 0) then
      Inc(FFrameSize);

    FFrameSize := FFrameSize shl 2;  // one slot is 4 bytes long

    FNumSlots := 0;
  end else begin
    FFrameSize := (144 * BITRATES[FVersion, FLayer - 1, FBitrateIndex]) div FREQUENCIES[FVersion, FSampleFrequency];

    if (FVersion = MPEG2_LSF) then
      FFrameSize := FFrameSize shr 1;

    if (FPaddingBit <> 0) then
      Inc(FFrameSize);

    // Layer III slots
    if (FLayer = 3) then begin
      if (FVersion = MPEG1) then begin
        if (FMode = SingleChannel) then
          Val1 := 17
        else
          Val1 := 32;

        if (FProtectionBit <> 0) then
          Val2 := 0
        else
          Val2 := 2;

        if FFrameSize > Val1 + Val2 + 4 then
          FNumSlots := FFrameSize - Val1 - Val2 - 4           // header size
        else
          FNumSlots := 0;
      end else begin  // MPEG-2 LSF
        if (FMode = SingleChannel) then
          Val1 := 9
        else
          Val1 := 17;

        if (FProtectionBit <> 0) then
          Val2 := 0
        else
          Val2 := 2;

        if FFrameSize > Val1 + Val2 + 4 then
          FNumSlots := FFrameSize - Val1 - Val2 - 4             // header size
        else
          FNumSlots := 0;
      end;
    end else
      FNumSlots := 0;
  end;

  if FFrameSize > 4 then
    Dec(FFrameSize, 4);  // subtract header size

  Result := FFrameSize;
end;

constructor THeader.Create;
begin
//  FFrameSize := 0;
//  FNumSlots := 0;
//  FCRC := nil;
//  FOffset := nil;
  Reset;
end;

procedure THeader.Reset;
begin
  FFrameSize := 0;
  FNumSlots := 0;
  FCRC := nil;
  if (FOffset <> nil) then FreeMem(FOffset);
  FOffset := nil;
  FInitialSync := False;
end;

procedure THeader.SoftResync;
begin
  FInitialSync := False;
end;

procedure THeader.DetachCRC;
begin
  // Do not Free — ownership is with TMPEGPlayer.FCRC / the var CRC argument
  FCRC := nil;
end;

destructor THeader.Destroy;
begin
  if (FOffset <> nil) then FreeMem(FOffset);
  inherited;
end;

function THeader.GetChecksumOK: Boolean;
begin
  Result := (FChecksum = FCRC.Checksum);
end;

function THeader.GetChecksums: Boolean;
begin
  Result := (FProtectionBit = 0);
end;

function THeader.GetFrequency: Cardinal;
begin
  if FSampleFrequency = Unknown then
    Result := 0
  else
    Result := FREQUENCIES[FVersion, FSampleFrequency];
end;

function THeader.GetPadding: Boolean;
begin
  Result := (FPaddingBit <> 0);
end;

// Returns the maximum number of frames in the stream
function THeader.MaxNumberOfFrames(Stream: TBitStream): Integer;
var Denom: Cardinal;
begin
  Denom := FFrameSize + 4;
  if (FPaddingBit <> 0) and (Denom > 0) then
    Dec(Denom);
  // Invalid frame size (false sync / free-format) would yield huge bogus durations
  if (FFrameSize < 24) or (Denom < 24) or (Bitrate = 0) then
    Result := 0
  else
    Result := Integer(Stream.StreamSize div Denom);
end;

// Returns the minimum number of frames in the stream
function THeader.MinNumberOfFrames(Stream: TBitStream): Integer;
var Denom: Cardinal;
begin
  Denom := FFrameSize + 5;
  if (FPaddingBit <> 0) and (Denom > 0) then
    Dec(Denom);
  if (FFrameSize < 24) or (Denom < 24) or (Bitrate = 0) then
    Result := 0
  else
    Result := Integer(Stream.StreamSize div Denom);
end;

const
  MSPerFrameArray: array[0..2, TSampleFrequency] of Single = (
    (8.707483,  8.0, 12.0, 0),
    (26.12245, 24.0, 36.0, 0),
    (26.12245, 24.0, 36.0, 0));
    
function THeader.MSPerFrame: Single;
begin
  if (FLayer >= 1) and (FLayer <= 3) and (FSampleFrequency <> Unknown) then
    Result := MSperFrameArray[FLayer - 1, FSampleFrequency]
  else
    Result := 0;
end;

function THeader.ReadHeader(Stream: TBitStream; var CRC: TCRC16): Boolean;
var HeaderString, ChannelBitrate: Cardinal;
    max, cf, lf, i: Integer;
    Valid: Boolean;
begin
  Result := False;
  repeat
    Valid := True;

    if (not FInitialSync) then begin
      if (not Stream.GetHeader(@HeaderString, INITIAL_SYNC)) then
      begin
        FLayer := 0;
        Exit;
      end;

      FVersion := TVersion((HeaderString shr 19) and 1);
      FSampleFrequency := TSampleFrequency((HeaderString shr 10) and 3);
      if (FSampleFrequency = Unknown) then begin
        // False sync (e.g. inside ID3) — skip 1 byte and keep searching
        FLayer := 0;
        Stream.SeekRelative(-3);
        Continue;
      end;

      Stream.SetSyncWord(HeaderString and $FFF80CC0);
      FInitialSync := True;
    end else begin
      if (not Stream.GetHeader(@HeaderString, STRICT_SYNC)) then
      begin
        FLayer := 0;
        Exit;
      end;
      FSampleFrequency := TSampleFrequency((HeaderString shr 10) and 3);
      if (FSampleFrequency = Unknown) then begin
        FLayer := 0;
        FInitialSync := False;
        Stream.SeekRelative(-3);
        Continue;
      end;
    end;

    FLayer := 4 - ((HeaderString shr 17) and 3);
    FProtectionBit := (HeaderString shr 16) and 1;
    FBitrateIndex := (HeaderString shr 12) and $F;
    FPaddingBit := (HeaderString shr 9) and 1;
    FMode := TMode((HeaderString shr 6) and 3);
    FModeExtension := (HeaderString shr 4) and 3;

    // Reject free-format / reserved bitrate / invalid layer (false sync in tags)
    if (FLayer < 1) or (FLayer > 3) or
       (FBitrateIndex = 0) or (FBitrateIndex = 15) then begin
      FLayer := 0;
      FInitialSync := False;
      Stream.SeekRelative(-3);
      Valid := False;
      Continue;
    end;

    if (FMode = JointStereo) then
      FIntensityStereoBound := (FModeExtension shl 2) + 4
    else
      FIntensityStereoBound := 0;

    FCopyright := ((HeaderString shr 3) and 1 <> 0);
    FOriginal := ((HeaderString shr 2) and 1 <> 0);

    // calculate number of subbands:
    if (FLayer = 1) then
      FNumberOfSubbands := 32
    else begin
      ChannelBitrate := FBitrateIndex;
      if (FMode <> SingleChannel) then
      begin
        if (ChannelBitrate = 4) then
          ChannelBitrate := 1
        else if ChannelBitrate > 4 then
          Dec(ChannelBitrate, 4)
        else if ChannelBitrate >= 1 then
          ChannelBitrate := 1; // low stereo bitrate index
      end;

      if (ChannelBitrate = 1) or (ChannelBitrate = 2) then begin
        if FSampleFrequency = ThirtyTwo then
          FNumberOfSubbands := 12
        else
          FNumberOfSubbands := 8;
      end else begin
        if (FSampleFrequency = FourtyEight) or
           ((ChannelBitrate >= 3) and (ChannelBitrate <= 5)) then
          FNumberOfSubbands := 27
        else
          FNumberOfSubbands := 30;
      end;
    end;

    if (FIntensityStereoBound > FNumberOfSubbands) then
      FIntensityStereoBound := FNumberOfSubbands;

    CalculateFrameSize;

    // < 24: invalid; > 2048: would overflow BitStream frame buffer
    if (FFrameSize < 24) or (FFrameSize > 2048) or (Bitrate = 0) then begin
      FInitialSync := False;
      Stream.SeekRelative(-3);
      Valid := False;
      Continue;
    end;

    // read framedata:
    if (not Stream.ReadFrame(FFrameSize)) then
      Exit;

    if (FProtectionBit = 0) then begin
      FChecksum := Stream.GetBits(16);
      // Prefer the caller's CRC object; Header only caches the same pointer.
      if CRC <> nil then
        FCRC := CRC
      else if FCRC = nil then
        FCRC := TCRC16.Create;
      if FCRC = nil then
        FCRC := TCRC16.Create;
      CRC := FCRC;
      FCRC.AddBits(HeaderString, 16);
    end else begin
      // No CRC in this frame — keep caller's object if any
      if CRC <> nil then
        FCRC := CRC;
    end;

{$IFDEF SEEK_STOP}
    if (FSampleFrequency = FourtyFourPointOne) then begin
      if (FOffset = nil) then begin
        max := MaxNumberOfFrames(Stream);
        // Cap allocation — a multi-hour 320kbps file is ~450k frames (~1.8 MB)
        if (max > 0) and (max < 10*1000*1000) then
          FOffset := AllocMem(max * sizeof(Cardinal));
      end;

      if FOffset <> nil then begin
        cf := Stream.CurrentFrame;
        lf := Stream.LastFrame;
        if ((cf > 0) and (cf = lf)) then
          FOffset[cf] := FOffset[cf-1] + FPaddingBit
        else
          FOffset[0] := FPaddingBit;
      end;
    end;
{$ENDIF}

  until Valid;

  Result := True;
end;

// Stream searching routines
function THeader.StreamSeek(Stream: TBitStream;
  SeekPos: Cardinal): Boolean;
begin
  if (FSampleFrequency = FourtyFourPointOne) then
    Result := Stream.SeekPad(SeekPos, FFrameSize - FPaddingBit, TObject(Self), FOffset)
  else
    Result := Stream.Seek(SeekPos, FFrameSize);
end;

function THeader.TotalMS(Stream: TBitStream): Single;
begin
  Result := MaxNumberOfFrames(Stream) * MSPerFrame;
end;

end.
