unit PeakBuffer;

{ Collects peak levels while decoding an MP3 — used to build waveforms.
  Supports progressive updates via OnBucket callback (may be called from
  the decoder thread). }

interface

uses
  SysUtils, SyncObjs, OBuffer, Header, Shared;

const
  DefaultPeakCount = 400;

type
  TBucketNotify = procedure(Sender: TObject; BucketIndex, TotalBuckets: Integer) of object;

  TPeakBuffer = class(TOBuffer)
  private
    FPeaks: array of Byte;
    FNumBuckets: Integer;
    FChannels: Integer;
    FSampleCount: Integer;
    FSamplesPerBucket: Integer;
    FMaxInBucket: Integer;
    FBucketIndex: Integer;
    FTotalEstimated: Integer;
    FLock: TCriticalSection;
    FOnBucket: TBucketNotify;
    FNotifyEvery: Integer;
    FSinceNotify: Integer;
    procedure FlushBucket;
  public
    constructor Create(ANumBuckets: Integer = DefaultPeakCount);
    destructor Destroy; override;

    procedure SetFormat(Channels, Frequency: Integer; Version: TVersion;
      Layer: Integer); override;
    procedure Append(Channel: Cardinal; Value: SmallInt); override;
    procedure WriteBuffer; override;
    procedure ClearBuffer; override;
    procedure SetStopFlag; override;
    procedure NoMoreData; override;

    procedure SetExpectedDuration(Seconds, Frequency, Channels: Integer);
    function CopyPeaks: TBytes;
    function FilledCount: Integer;
//    function IsComplete: Boolean;
    property NumBuckets: Integer read FNumBuckets;
    property OnBucket: TBucketNotify read FOnBucket write FOnBucket;
    property NotifyEvery: Integer read FNotifyEvery write FNotifyEvery;
  end;

  { Tracks a single max-abs sample value — for one-frame decode sampling. }
  TMaxPeakBuffer = class(TOBuffer)
  private
    FMaxAbs: Integer;
  public
    procedure Append(Channel: Cardinal; Value: SmallInt); override;
    procedure WriteBuffer; override;
    procedure ClearBuffer; override;
    procedure SetStopFlag; override;
    procedure NoMoreData; override;
    procedure ResetMax;
    function PeakByte: Byte;
    property MaxAbs: Integer read FMaxAbs;
  end;

implementation

constructor TPeakBuffer.Create(ANumBuckets: Integer);
begin
  inherited Create;
  if ANumBuckets < 16 then
    ANumBuckets := 16;
  FNumBuckets := ANumBuckets;
  SetLength(FPeaks, FNumBuckets);
  FChannels := 2;
  FSamplesPerBucket := 1152;
  FBucketIndex := 0;
  FSampleCount := 0;
  FMaxInBucket := 0;
  FTotalEstimated := 0;
  FNotifyEvery := 4;
  FSinceNotify := 0;
  FLock := TCriticalSection.Create;
end;

destructor TPeakBuffer.Destroy;
begin
  FLock.Free;
  SetLength(FPeaks, 0);
  inherited;
end;

procedure TPeakBuffer.SetExpectedDuration(Seconds, Frequency, Channels: Integer);
var
  TotalSamples: Int64;
begin
  if (Seconds <= 0) or (Frequency <= 0) then
    Exit;
  if Channels < 1 then
    Channels := 1;
  TotalSamples := Int64(Seconds) * Frequency;
  FSamplesPerBucket := Integer(TotalSamples div FNumBuckets);
  if FSamplesPerBucket < 64 then
    FSamplesPerBucket := 64;
  FTotalEstimated := Integer(TotalSamples);
end;

procedure TPeakBuffer.SetFormat(Channels, Frequency: Integer; Version: TVersion;
  Layer: Integer);
begin
  FChannels := Channels;
  if FChannels < 1 then
    FChannels := 1;
  if (FTotalEstimated = 0) and (Frequency > 0) then
    FSamplesPerBucket := Frequency div 10;
  if FSamplesPerBucket < 64 then
    FSamplesPerBucket := 64;
end;

procedure TPeakBuffer.FlushBucket;
var
  Amp: Integer;
  Notify: Boolean;
begin
  if FBucketIndex >= FNumBuckets then
    Exit;

  Amp := FMaxInBucket;
  if Amp > 32767 then
    Amp := 32767;

  FLock.Enter;
  try
    FPeaks[FBucketIndex] := Byte(Amp shr 7);
    Inc(FBucketIndex);
    Inc(FSinceNotify);
    Notify := (FSinceNotify >= FNotifyEvery) or (FBucketIndex >= FNumBuckets);
    if Notify then
      FSinceNotify := 0;
  finally
    FLock.Leave;
  end;

  FMaxInBucket := 0;
  FSampleCount := 0;

  if Notify and Assigned(FOnBucket) then
    FOnBucket(Self, FBucketIndex, FNumBuckets);
end;

procedure TPeakBuffer.Append(Channel: Cardinal; Value: SmallInt);
var
  A: Integer;
begin
  if Channel <> 0 then
    Exit;
  A := Abs(Value);
  if A > FMaxInBucket then
    FMaxInBucket := A;
  Inc(FSampleCount);
  if FSampleCount >= FSamplesPerBucket then
    FlushBucket;
end;

procedure TPeakBuffer.WriteBuffer;
begin
end;

procedure TPeakBuffer.ClearBuffer;
begin
  FLock.Enter;
  try
    FBucketIndex := 0;
    FSampleCount := 0;
    FMaxInBucket := 0;
    FSinceNotify := 0;
    if Length(FPeaks) > 0 then
      FillChar(FPeaks[0], Length(FPeaks), 0);
  finally
    FLock.Leave;
  end;
end;

procedure TPeakBuffer.SetStopFlag;
begin
end;

procedure TPeakBuffer.NoMoreData;
begin
  if FSampleCount > 0 then
    FlushBucket;
  FLock.Enter;
  try
    while FBucketIndex < FNumBuckets do begin
      FPeaks[FBucketIndex] := 0;
      Inc(FBucketIndex);
    end;
  finally
    FLock.Leave;
  end;
  if Assigned(FOnBucket) then
    FOnBucket(Self, FNumBuckets, FNumBuckets);
end;

function TPeakBuffer.CopyPeaks: TBytes;
var
  i, n: Integer;
begin
  FLock.Enter;
  try
    n := FNumBuckets;
    SetLength(Result, n);
    for i := 0 to n - 1 do
      if i < Length(FPeaks) then
        Result[i] := FPeaks[i]
      else
        Result[i] := 0;
  finally
    FLock.Leave;
  end;
end;

function TPeakBuffer.FilledCount: Integer;
begin
  FLock.Enter;
  try
    Result := FBucketIndex;
  finally
    FLock.Leave;
  end;
end;


{ TMaxPeakBuffer }

procedure TMaxPeakBuffer.ResetMax;
begin
  FMaxAbs := 0;
end;

procedure TMaxPeakBuffer.Append(Channel: Cardinal; Value: SmallInt);
var
  A: Integer;
begin
  if Channel <> 0 then
    Exit;
  A := Abs(Value);
  if A > FMaxAbs then
    FMaxAbs := A;
end;

procedure TMaxPeakBuffer.WriteBuffer;
begin
end;

procedure TMaxPeakBuffer.ClearBuffer;
begin
  FMaxAbs := 0;
end;

procedure TMaxPeakBuffer.SetStopFlag;
begin
end;

procedure TMaxPeakBuffer.NoMoreData;
begin
end;

function TMaxPeakBuffer.PeakByte: Byte;
var
  A: Integer;
begin
  A := FMaxAbs;
  if A > 32767 then
    A := 32767;
  Result := Byte(A shr 7);
end;

end.
