unit WaveAnalyzer;

{ Background MP3 peak analysis using FAST frame sampling
  (only ~NumBuckets frames are fully decoded). }

interface

uses
  SysUtils, Classes, Windows, Messages, SyncObjs, MPEGPlayer, PeakBuffer, Header;

const
  WM_WAVEPROGRESS = WM_APP + 80;
  WM_WAVEDONE     = WM_APP + 81;

type
  TWaveAnalyzeResult = record
    Peaks: TBytes;
    DurationSec: Integer;
    Bitrate: Integer;
    Frequency: Integer;
    Success: Boolean;
    ErrorMsg: string;
  end;

  PWaveJobResult = ^TWaveJobResult;
  TWaveJobResult = record
    Track: Pointer;
    ResultData: TWaveAnalyzeResult;
    Snapshot: TBytes;
    Filled: Integer;
    Total: Integer;
    Lock: TCriticalSection;
    Done: Boolean;
  end;

  TWaveAnalyzeJob = class(TThread)
  private
    FFileName: string;
    FNumBuckets: Integer;
    FNotifyWnd: HWND;
    FShared: PWaveJobResult;
    FLastPostTick: Cardinal;
    procedure PostProgress(Filled, Total: Integer);
    procedure OnPeakProgress(Filled, Total: Integer;
      const Snapshot: TBytes);
  protected
    procedure Execute; override;
  public
    constructor Create(const AFileName: string; ANumBuckets: Integer;
      ANotifyWnd: HWND; AShared: PWaveJobResult);
  end;

function CreateWaveJobResult(Track: Pointer; TotalBuckets: Integer): PWaveJobResult;
procedure FreeWaveJobResult(var P: PWaveJobResult);

implementation

function CreateWaveJobResult(Track: Pointer; TotalBuckets: Integer): PWaveJobResult;
begin
  New(Result);
  FillChar(Result^, SizeOf(Result^), 0);
  Result.Track := Track;
  Result.Total := TotalBuckets;
  Result.Lock := TCriticalSection.Create;
  Result.Done := False;
  Result.ResultData.Success := False;
  SetLength(Result.Snapshot, TotalBuckets);
end;

procedure FreeWaveJobResult(var P: PWaveJobResult);
begin
  if P = nil then
    Exit;
  P.Lock.Free;
  SetLength(P.Snapshot, 0);
  SetLength(P.ResultData.Peaks, 0);
  Dispose(P);
  P := nil;
end;

constructor TWaveAnalyzeJob.Create(const AFileName: string; ANumBuckets: Integer;
  ANotifyWnd: HWND; AShared: PWaveJobResult);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FFileName := AFileName;
  FNumBuckets := ANumBuckets;
  FNotifyWnd := ANotifyWnd;
  FShared := AShared;
  FLastPostTick := 0;
end;

procedure TWaveAnalyzeJob.PostProgress(Filled, Total: Integer);
var
  NowTick: Cardinal;
begin
  if (FShared = nil) or (FNotifyWnd = 0) then
    Exit;
  // Throttle UI updates to ~20/sec
  NowTick := GetTickCount;
  if (Filled < Total) and (NowTick - FLastPostTick < 50) then
    Exit;
  FLastPostTick := NowTick;

  FShared.Lock.Enter;
  try
    FShared.Filled := Filled;
    FShared.Total := Total;
  finally
    FShared.Lock.Leave;
  end;
  PostMessage(FNotifyWnd, WM_WAVEPROGRESS, WPARAM(FShared.Track),
    LPARAM(Filled and $FFFF) or (LPARAM(Total and $FFFF) shl 16));
end;

procedure TWaveAnalyzeJob.OnPeakProgress(Filled, Total: Integer;
  const Snapshot: TBytes);
begin
  if FShared = nil then Exit;
  FShared.Lock.Enter;
  try
    FShared.Filled := Filled;
    FShared.Total := Total;
    SetLength(FShared.Snapshot, Length(Snapshot));
    if Length(Snapshot) > 0 then
      Move(Snapshot[0], FShared.Snapshot[0], Length(Snapshot));
  finally
    FShared.Lock.Leave;
  end;
  PostProgress(Filled, Total);   // existing PostMessage to UI
end;


procedure TWaveAnalyzeJob.Execute;
var
  Player: TMPEGPlayer;
  R: TWaveAnalyzeResult;
  Peaks: TBytes;
  i, n: Integer;
  Dur, Br, Freq: Integer;
begin
  R.Success := False;
  R.DurationSec := 0;
  R.Bitrate := 0;
  R.Frequency := 0;
  R.ErrorMsg := '';
  SetLength(R.Peaks, 0);

  if FShared = nil then
    Exit;

  if not FileExists(FFileName) then begin
    R.ErrorMsg := 'File not found';
    FShared.Lock.Enter;
    try
      FShared.ResultData := R;
      FShared.Done := True;
    finally
      FShared.Lock.Leave;
    end;
    if FNotifyWnd <> 0 then
      PostMessage(FNotifyWnd, WM_WAVEDONE, WPARAM(FShared.Track), 0);
    Exit;
  end;

  Player := TMPEGPlayer.Create;
  try
    try
      Player.LoadFromFile(FFileName);
      Dur := Player.Length;
      Br := Player.Bitrate;
      Freq := Player.Frequency;

      R.DurationSec := Dur;
      R.Bitrate := Br;
      R.Frequency := Freq;

      FShared.Lock.Enter;
      try
        FShared.ResultData.DurationSec := Dur;
        FShared.ResultData.Bitrate := Br;
        FShared.ResultData.Frequency := Freq;
      finally
        FShared.Lock.Leave;
      end;
      PostProgress(0, FNumBuckets);

      if Dur <= 0 then begin
        R.ErrorMsg := 'Could not read duration';
      end else if Terminated then begin
        R.ErrorMsg := 'Cancelled';
      end else begin
        // FAST path: sample ~NumBuckets frames only
        Peaks := Player.SamplePeaks(FNumBuckets, Dur, Br, Freq, OnPeakProgress);
        // SamplePeaks may update duration outs; publish progressive fill
        n := Length(Peaks);
        for i := 0 to n - 1 do begin
          if Terminated then
            Break;
          FShared.Lock.Enter;
          try
            if Length(FShared.Snapshot) < n then
              SetLength(FShared.Snapshot, n);
            FShared.Snapshot[i] := Peaks[i];
            FShared.Filled := i + 1;
            FShared.Total := n;
          finally
            FShared.Lock.Leave;
          end;
          if (i and 3) = 0 then
            PostProgress(i + 1, n);
        end;

        R.Peaks := Peaks;
        R.DurationSec := Dur;
        R.Bitrate := Br;
        R.Frequency := Freq;
        R.Success := Length(Peaks) > 0;
        if not R.Success then
          R.ErrorMsg := 'No peaks collected';
      end;
    except
      on E: Exception do
        R.ErrorMsg := E.Message;
    end;
  finally
    Player.Free;
  end;

  FShared.Lock.Enter;
  try
    FShared.ResultData := R;
    if Length(R.Peaks) > 0 then begin
      SetLength(FShared.Snapshot, Length(R.Peaks));
      Move(R.Peaks[0], FShared.Snapshot[0], Length(R.Peaks));
      FShared.Filled := Length(R.Peaks);
      FShared.Total := Length(R.Peaks);
    end;
    FShared.Done := True;
  finally
    FShared.Lock.Leave;
  end;

  if FNotifyWnd <> 0 then begin
    PostProgress(FNumBuckets, FNumBuckets);
    PostMessage(FNotifyWnd, WM_WAVEDONE, WPARAM(FShared.Track), 0);
  end;
end;

end.
