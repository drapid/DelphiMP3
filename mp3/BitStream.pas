(*
 *  File:     $RCSfile: BitStream.pas,v $
 *  Revision: $Revision: 1.2 $
 *  Version : $Id: BitStream.pas,v 1.2 2003/04/26 21:39:30 fobmagog Exp $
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
{$DEFINE DAMN_INTEL_BYTE_ORDER}
unit BitStream;

interface
uses
  Windows, SysUtils, Classes, BitReserve;

type
  TSyncMode = (INITIAL_SYNC, STRICT_SYNC);


const
  BUFFERINTSIZE = 512;  // 2048 bytes — headroom above max MPEG frame (~1730)
  // max. 1730 bytes per frame: 144 * 384kbit/s / 32000 Hz + 2 Bytes CRC

type
  // Class to extract bitstrings from files:
  TBitStream = class
  private
    FStream: TStream;

    FBuffer: array[0..BUFFERINTSIZE-1] of Cardinal;
    FFrameSize: Cardinal;     // number of valid bytes in buffer
    FWordPointer: PCardinal;  // position of next unsigned int for get_bits()
    FBitIndex: Cardinal;      // number (0-31, from MSB to LSB) of next bit for get_bits()
    FSyncWord: Cardinal;
    FSingleChMode: Boolean;
    FCurrentFrameNumber: Integer;
    FLastFrameNumber: Integer;
    FAudioStart: Int64;       // byte offset of first MPEG frame (after ID3)

  public
    NonSeekable: Boolean;
    StreamHandle: Pointer;
    PlayerObj: Pointer;

    property CurrentFrame: Integer read FCurrentFrameNumber;
    property LastFrame: Integer read FLastFrameNumber;

    constructor Create(Stream: TStream);
    destructor Destroy; override;

    function Restart: Boolean;
    procedure SeekRelative(Offset: Integer);
    function SeekAbsolute(const Pos: Int64): Boolean;
    procedure SkipID3v2;
    function GetHeader(HeaderString: PCardinal; SyncMode: TSyncMode): Boolean;
    procedure MarkAudioStart;
    property AudioStart: Int64 read FAudioStart;
    // get next 32 bits from bitstream in an unsigned int,
    // returned value False => end of stream
    function ReadFrame(ByteSize: Cardinal): Bool;
    // fill buffer with data from bitstream, returned value False => end of stream
    function GetBits(NumberOfBits: Cardinal): Cardinal;
    // read bits (1 <= number_of_bits <= 16) from buffer into the lower bits
    // of an unsigned int. The LSB contains the latest read bit of the stream.
    function GetBitsFloat(NumberOfBits: Cardinal): Single;
    // read bits (1 <= number_of_bits <= 16) from buffer into the lower bits
    // of a floating point. The LSB contains the latest read bit of the stream.
    procedure SetSyncWord(SyncWord: Cardinal);
    // Set the word we want to sync the header to, in
    // Big-Endian byte order
    function StreamSize: Cardinal;
    // Returns the size, in bytes, of the input stream.

    // Stream searching routines (Jeff Tsay)
    function Seek(Frame: Integer; FrameSize: Integer): Boolean;
    // Seeks to frames
    function SeekPad(Frame: Integer; FrameSize: Integer; var Header: TObject{THeader}; Offset: PCardinalArray): Boolean;
    // Seeks frames for 44.1 or 22.05 kHz (padded) files
  end;

implementation
uses
  CRC, Header;

function SwapInt32(Value: Cardinal): Cardinal;
begin
  Result := (Value shl 24) or ((Value shl 8) and $00ff0000) or
            ((Value shr 8) and $0000ff00) or (Value shr 24);
end;

{ TBitStream }

constructor TBitStream.Create(Stream: TStream);
begin
  FStream := Stream;
  FAudioStart := 0;
  Restart;
  NonSeekable := False;
  // Skip ID3v2 at once so first sync does not byte-scan a multi-MB tag
  SkipID3v2;
end;

destructor TBitStream.Destroy;
begin
  FreeAndNil(FStream);
  
  inherited Destroy;
end;

function TBitStream.StreamSize: Cardinal;
begin
  Result := FStream.Size;
end;

const
  BitMask: array[0..17] of Cardinal = (
    0,  // dummy
    $00000001, $00000003, $00000007, $0000000F,
    $0000001F, $0000003F, $0000007F, $000000FF,
    $000001FF, $000003FF, $000007FF, $00000FFF,
    $00001FFF, $00003FFF, $00007FFF, $0000FFFF,
    $0001FFFF);

function TBitStream.GetBits(NumberOfBits: Cardinal): Cardinal;
var
  ReturnValue: Cardinal;
  Sum: Cardinal;
  BufStart, BufEnd: NativeUInt;
begin
  Result := 0;
  if NumberOfBits = 0 then
    Exit;
  // BitMask is only defined for 0..17; MPEG uses at most 16 (occasionally 17)
  if NumberOfBits > 17 then
    NumberOfBits := 17;

  // Guard against FWordPointer walking past the frame buffer (corrupt stream,
  // oversized frame, or decode after a failed/short ReadFrame).
  BufStart := NativeUInt(@FBuffer[0]);
  BufEnd := BufStart + NativeUInt(BUFFERINTSIZE) * SizeOf(Cardinal);
  if (FWordPointer = nil) or
     (NativeUInt(FWordPointer) < BufStart) or
     (NativeUInt(FWordPointer) >= BufEnd) then
    Exit;

  Sum := FBitIndex + NumberOfBits;

  if Sum <= 32 then begin
    Result := (FWordPointer^ shr (32 - Sum)) and BitMask[NumberOfBits];
    Inc(FBitIndex, NumberOfBits);
    if FBitIndex = 32 then begin
      FBitIndex := 0;
      Inc(FWordPointer);
    end;
    Exit;
  end;

  // Need the next word as well
  if NativeUInt(FWordPointer) + SizeOf(Cardinal) >= BufEnd then
    Exit;

{$IFDEF DAMN_INTEL_BYTE_ORDER}
  PWord(@PByteArray(@ReturnValue)[2])^ := PWord(FWordPointer)^;
  Inc(FWordPointer);
  PWord(@ReturnValue)^ := PWord(@PByteArray(FWordPointer)[2])^;
{$ELSE}
  PWord(@ReturnValue)^ := PWord(@PByteArray(FWordPointer)[2])^;
  Inc(FWordPointer);
  PWord(@PByteArray(@ReturnValue)[2])^ := PWord(FWordPointer)^;
{$ENDIF}

  ReturnValue := ReturnValue shr (48 - Sum);	// returnvalue >>= 16 - (number_of_bits - (32 - bitindex))
  Result := ReturnValue and BitMask[NumberOfBits];
  FBitIndex := Sum - 32;
end;

function TBitStream.GetBitsFloat(NumberOfBits: Cardinal): Single;
begin
  PCardinal(@Result)^ := GetBits(NumberOfBits);
end;

function TBitStream.GetHeader(HeaderString: PCardinal;
  SyncMode: TSyncMode): Boolean;
var
  Sync: Boolean;
  NumRead, i, Keep: Integer;
  Buf: array[0..8191] of Byte;
  V: Cardinal;
begin
  if SyncMode = INITIAL_SYNC then begin
    { Buffered scan — much faster than Read(4)+Seek(-3) per byte (ID3 / post-seek). }
    while True do begin
      NumRead := FStream.Read(Buf, SizeOf(Buf));
      if NumRead < 4 then begin
        Result := False;
        Exit;
      end;
      i := 0;
      while i <= NumRead - 4 do begin
        { MPEG sync in file order: FF Ex/Fx (layer bits etc.) }
        if (Buf[i] = $FF) and ((Buf[i + 1] and $E0) = $E0) then begin
          { Also reject reserved layer 00 and invalid bitrate/freq quickly:
            layer bits in low 2 bits of second nibble of byte1 after mask }
          V := Cardinal(Buf[i]) or (Cardinal(Buf[i + 1]) shl 8) or
               (Cardinal(Buf[i + 2]) shl 16) or (Cardinal(Buf[i + 3]) shl 24);
          { Match original LE check (HeaderString^ and $0000F0FF) = $0000F0FF }
          if (V and $0000F0FF) = $0000F0FF then begin
            { Position stream at this header }
            Keep := NumRead - i;
            FStream.Seek(-Keep, soFromCurrent);
            NumRead := FStream.Read(HeaderString^, 4);
            if NumRead <> 4 then begin
              Result := False;
              Exit;
            end;
{$IFDEF DAMN_INTEL_BYTE_ORDER}
            HeaderString^ := SwapInt32(HeaderString^);
{$ENDIF}
            Inc(FCurrentFrameNumber);
{$IFDEF SEEK_STOP}
            if FLastFrameNumber < FCurrentFrameNumber then
              FLastFrameNumber := FCurrentFrameNumber;
{$ENDIF}
            Result := True;
            Exit;
          end;
        end;
        Inc(i);
      end;
      { Overlap 3 bytes so we do not miss a sync straddling buffer boundary }
      if NumRead >= 3 then
        FStream.Seek(-3, soFromCurrent);
    end;
  end;

  { STRICT_SYNC: sequential 4-byte steps (already in-frame stream) }
  repeat
    // Read 4 bytes from the file, placing the number of bytes actually
    // read in numread
    NumRead := FStream.Read(HeaderString^, 4);
    Result := (NumRead = 4);
    if (not Result) then
      Exit;

    Sync := ((HeaderString^ and $000CF8FF) = FSyncWord) and
            (((HeaderString^ and $C0000000) = $C0000000) = FSingleChMode);

    if (not Sync) then
      // rewind 3 bytes in the file so we can try to sync again, if
      // successful set result to TRUE
      FStream.Seek(-3, soFromCurrent);
  until (Sync) or (not Result);

  if (not Result) then
    exit;

{$IFDEF DAMN_INTEL_BYTE_ORDER}
  HeaderString^ := SwapInt32(HeaderString^);
{$ENDIF}

  Inc(FCurrentFrameNumber);

{$IFDEF SEEK_STOP}
  if (FLastFrameNumber < FCurrentFrameNumber) then
    FLastFrameNumber := FCurrentFrameNumber;
{$ENDIF}

  Result := True;
end;

function TBitStream.ReadFrame(ByteSize: Cardinal): Bool;
var
  NumRead: Integer;
  MaxBytes: Cardinal;
{$IFDEF DAMN_INTEL_BYTE_ORDER}
  WordP: PCardinal;
  LastIdx: Cardinal;
{$ENDIF}
begin
  // read bytesize bytes from the file, placing the number of bytes
  // actually read in numread and setting result to TRUE if
  // successful
  NumRead := 0;
  FWordPointer := @FBuffer[0];
  FBitIndex := 0;

  // Never read past FBuffer — oversized FrameSize (bad header) used to
  // smash the stack and later crash in GetBits.
  MaxBytes := SizeOf(FBuffer);
  if ByteSize > MaxBytes then
    ByteSize := MaxBytes;

  FFrameSize := ByteSize;
  if ByteSize > 0 then
   begin
    FillChar(FBuffer, SizeOf(FBuffer), 0);
    NumRead := FStream.Read(FBuffer, ByteSize);
    FWordPointer := @FBuffer[0];
    FBitIndex := 0;

{$IFDEF DAMN_INTEL_BYTE_ORDER}
    if NumRead > 0 then begin
      LastIdx := Cardinal(NumRead - 1) shr 2;
      if LastIdx >= BUFFERINTSIZE then
        LastIdx := BUFFERINTSIZE - 1;
      WordP := @FBuffer[LastIdx];
      while NativeUInt(WordP) >= NativeUInt(@FBuffer[0]) do begin
        WordP^ := SwapInt32(WordP^);
        if WordP = @FBuffer[0] then
          Break;
        Dec(WordP);
      end;
    end;
{$ENDIF}
  end;

  Result := (ByteSize = 0) or (Cardinal(NumRead) = FFrameSize);
end;

function TBitStream.Restart: Boolean;
begin
  if FAudioStart > 0 then
    FStream.Seek(FAudioStart, soFromBeginning)
  else
    FStream.Seek(0, soFromBeginning);
  FWordPointer := @FBuffer;
  FBitIndex := 0;

  // Seeking variables
  FCurrentFrameNumber := -1;
  FLastFrameNumber := -1;
  Result := True;
end;

procedure TBitStream.SeekRelative(Offset: Integer);
begin
  FStream.Seek(Offset, soFromCurrent);
end;

function TBitStream.SeekAbsolute(const Pos: Int64): Boolean;
begin
  Result := False;
  if NonSeekable then
    Exit;
  if (Pos < 0) or (Pos >= FStream.Size) then
    Exit;
  FStream.Seek(Pos, soFromBeginning);
  Result := True;
end;

procedure TBitStream.SkipID3v2;
var
  H: array[0..9] of Byte;
  N: Integer;
  Size: Integer;
begin
  FAudioStart := 0;
  if FStream.Read(H, 10) <> 10 then begin
    FStream.Seek(0, soFromBeginning);
    Exit;
  end;
  // ID3v2 header: 'ID3' + version + flags + 4-byte syncsafe size
  if (H[0] = Ord('I')) and (H[1] = Ord('D')) and (H[2] = Ord('3')) then begin
    Size := ((H[6] and $7F) shl 21) or
            ((H[7] and $7F) shl 14) or
            ((H[8] and $7F) shl 7) or
             (H[9] and $7F);
    // 10-byte header + tag body (+ optional footer 10 if flag bit 4)
    N := 10 + Size;
    if (H[5] and $10) <> 0 then
      Inc(N, 10);
    FStream.Seek(N, soFromBeginning);
    FAudioStart := N;
  end else
    FStream.Seek(0, soFromBeginning);
end;

procedure TBitStream.MarkAudioStart;
begin
  // Call after first successful frame header is consumed (position at frame body).
  // Audio start = current pos - 4 (header) — used only if SkipID3v2 did not run.
  if FAudioStart = 0 then begin
    FAudioStart := FStream.Position - 4;
    if FAudioStart < 0 then
      FAudioStart := 0;
  end;
end;

function TBitStream.Seek(Frame, FrameSize: Integer): Boolean;
var
  Off: Int64;
begin
  FCurrentFrameNumber := Frame - 1;
  if (NonSeekable) then begin
    Result := False;
    Exit;
  end;
  if FrameSize < 1 then begin
    Result := False;
    Exit;
  end;
  // Offset from first audio frame (after ID3), not from file start
  Off := FAudioStart + Int64(Frame) * (Int64(FrameSize) + 4);
  if Off < 0 then
    Off := 0;
  if Off >= FStream.Size then begin
    Result := False;
    Exit;
  end;
  FStream.Seek(Off, soFromBeginning);
  Result := True;
end;

function TBitStream.SeekPad(Frame, FrameSize: Integer;
  var Header: TObject; Offset: PCardinalArray): Boolean;
var CRC: TCRC16;
    TotalFrameSize: Integer;
    Diff: Integer;
begin
  // base_frame_size is the frame size _without_ padding.
  if (NonSeekable) then begin
    Result := False;
    exit;
  end;

  CRC := nil;

  TotalFrameSize := FrameSize + 4;

  if (FLastFrameNumber < Frame) then begin
    if (FLastFrameNumber >= 0) then
      Diff := Offset[FLastFrameNumber]
    else
      Diff := 0;

    // set the file pointer to ((last_frame_number+1) * total_frame_size)
    // bytes after the beginning of the file
    FStream.Seek((FLastFrameNumber + 1) * TotalFrameSize + Diff, soFromBeginning);
    FCurrentFrameNumber := FLastFrameNumber;

    repeat
      if (not THeader(Header).ReadHeader(Self, CRC)) then begin
        Result := False;
        exit;
      end;
    until (FLastFrameNumber >= Frame);

    Result := True;
  end else begin
    if (Frame > 0) then
      Diff := Offset[Frame-1]
    else
      Diff := 0;

    // set the file pointer to (frame * total_frame_size  + diff) bytes
    // after the beginning of the file
    FStream.Seek(Frame * TotalFrameSize + Diff, soFrombeginning);
    FCurrentFrameNumber := Frame - 1;
    Result := THeader(Header).ReadHeader(Self, CRC);
  end;
  
  if (CRC <> nil) then
    FreeAndNil(CRC);
end;

procedure TBitStream.SetSyncWord(SyncWord: Cardinal);
begin
{$IFDEF DAMN_INTEL_BYTE_ORDER}
  FSyncWord := SwapInt32(Syncword and $FFFFFF3F);
{$ELSE}
  FSyncWord := SyncWord and $FFFFFF3F;
{$ENDIF}

  FSingleChMode := ((SyncWord and $000000C0) = $000000C0);
end;

end.
