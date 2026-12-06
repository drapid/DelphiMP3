unit wmain;

interface

uses
  Windows, Messages, SysUtils, Variants, Classes, Graphics, Controls, Forms,
  Dialogs, StdCtrls, ExtCtrls, ShellAPI, Math, SyncObjs,
  MPEGPlayer, DirectSoundOut, WaveAnalyzer, PeakBuffer, Header;

const
  ItemHeight = 72;
  WavePadding = 8;
  TextBandHeight = 20;

type
  TTrackState = (tsEmpty, tsAnalyzing, tsReady, tsError);

  TTrackItem = class
  private
    FFileName: string;
    FDisplayName: string;
    FPeaks: TBytes;
    FPeaksLock: TCriticalSection;
    FFilledBuckets: Integer;
    FDuration: Integer;
    FBitrate: Integer;
    FState: TTrackState;
    FError: string;
    FPlayer: TMPEGPlayer;
    FWaveOut: TDirectSoundOut;
    FJob: TWaveAnalyzeJob;
    FShared: PWaveJobResult;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;

    procedure PrepareAnalyze;
    procedure AttachJob(Job: TWaveAnalyzeJob; Shared: PWaveJobResult);
    procedure ApplyProgress(Filled, Total: Integer; const Snapshot: TBytes;
      DurationSec, Bitrate: Integer);
    procedure ApplyDone(const R: TWaveAnalyzeResult);
    procedure CancelAnalyze;
    function DetachShared: PWaveJobResult;
    function SharedPtr: PWaveJobResult;

    procedure Play;
    procedure StopPlay;
    function IsPlaying: Boolean;
    function HasPlayer: Boolean;
    function PositionSec: Integer;
    function Progress: Single;
    function AnalyzeProgress: Single;
    function GetPeaksCopy: TBytes;

    property FileName: string read FFileName;
    property DisplayName: string read FDisplayName;
    property Duration: Integer read FDuration;
    property Bitrate: Integer read FBitrate;
    property State: TTrackState read FState;
    property ErrorMsg: string read FError;
  end;

  TForm1 = class(TForm)
    List: TListBox;
    StatusBar: TPanel;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure ListDrawItem(Control: TWinControl; Index: Integer;
      Rect: TRect; State: TOwnerDrawState);
    procedure ListDblClick(Sender: TObject);
    procedure ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FActiveJobs: Integer;
    FItemBmp: TBitmap; // offscreen buffer for one list row
    procedure WMDropFiles(var Msg: TMessage); message WM_DROPFILES;
    procedure WMWaveProgress(var Msg: TMessage); message WM_WAVEPROGRESS;
    procedure WMWaveDone(var Msg: TMessage); message WM_WAVEDONE;
    procedure OnIdle(Sender: TObject; var Done: Boolean);
    procedure AddFile(const FileName: string);
    procedure DrawWaveform(Canvas: TCanvas; const R: TRect; const Peaks: TBytes;
      Progress, AnalyzeProg: Single; Selected: Boolean; Analyzing: Boolean);
    function FormatDuration(Sec: Integer): string;
    procedure StopAll;
    procedure InvalidateTrack(t: TTrackItem);
    function FindTrack(P: Pointer): TTrackItem;
    procedure EnsureItemBmp(W, H: Integer);
  public
  end;

var
  Form1: TForm1;

implementation

{$R *.dfm}

{ TTrackItem }

constructor TTrackItem.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
  FDisplayName := ExtractFileName(AFileName);
  FState := tsEmpty;
  FDuration := 0;
  FBitrate := 0;
  FPlayer := nil;
  FWaveOut := nil;
  FJob := nil;
  FShared := nil;
  FFilledBuckets := 0;
  FPeaksLock := TCriticalSection.Create;
  SetLength(FPeaks, 0);
end;

destructor TTrackItem.Destroy;
begin
  CancelAnalyze;
  StopPlay;
  FPeaksLock.Free;
  inherited;
end;

procedure TTrackItem.CancelAnalyze;
var
  P: PWaveJobResult;
begin
  if Assigned(FJob) then begin
    FJob.Terminate;
    FJob := nil; // FreeOnTerminate
  end;
  P := FShared;
  FShared := nil;
  if P <> nil then
    FreeWaveJobResult(P);
end;

function TTrackItem.DetachShared: PWaveJobResult;
begin
  Result := FShared;
  FShared := nil;
end;

function TTrackItem.SharedPtr: PWaveJobResult;
begin
  Result := FShared;
end;

procedure TTrackItem.PrepareAnalyze;
begin
  CancelAnalyze;
  FState := tsAnalyzing;
  FError := '';
  FFilledBuckets := 0;
  FPeaksLock.Enter;
  try
    SetLength(FPeaks, DefaultPeakCount);
    if Length(FPeaks) > 0 then
      FillChar(FPeaks[0], Length(FPeaks), 0);
  finally
    FPeaksLock.Leave;
  end;
end;

procedure TTrackItem.AttachJob(Job: TWaveAnalyzeJob; Shared: PWaveJobResult);
begin
  FJob := Job;
  FShared := Shared;
end;

procedure TTrackItem.ApplyProgress(Filled, Total: Integer; const Snapshot: TBytes;
  DurationSec, Bitrate: Integer);
var
  i, n: Integer;
begin
  if DurationSec > 0 then
    FDuration := DurationSec;
  if Bitrate > 0 then
    FBitrate := Bitrate;
  FPeaksLock.Enter;
  try
    n := Length(Snapshot);
    if n > 0 then begin
      SetLength(FPeaks, n);
      for i := 0 to n - 1 do
        FPeaks[i] := Snapshot[i];
    end;
    if Filled > FFilledBuckets then
      FFilledBuckets := Filled;
  finally
    FPeaksLock.Leave;
  end;
end;

procedure TTrackItem.ApplyDone(const R: TWaveAnalyzeResult);
var
  i, n: Integer;
begin
  FJob := nil;
  if R.DurationSec > 0 then
    FDuration := R.DurationSec;
  if R.Bitrate > 0 then
    FBitrate := R.Bitrate;

  if R.Success or (Length(R.Peaks) > 0) then begin
    FPeaksLock.Enter;
    try
      n := Length(R.Peaks);
      if n = 0 then
        n := Length(FPeaks);
      if Length(R.Peaks) > 0 then begin
        SetLength(FPeaks, Length(R.Peaks));
        for i := 0 to High(R.Peaks) do
          FPeaks[i] := R.Peaks[i];
      end;
      FFilledBuckets := Length(FPeaks);
    finally
      FPeaksLock.Leave;
    end;
    FState := tsReady;
    FError := '';
  end else begin
    // Still mark ready if we have duration — allow playback
    if FDuration > 0 then begin
      FState := tsReady;
      FError := R.ErrorMsg;
    end else begin
      FState := tsError;
      FError := R.ErrorMsg;
      if FError = '' then
        FError := 'Analyze failed';
    end;
  end;
end;

function TTrackItem.GetPeaksCopy: TBytes;
var
  i, n: Integer;
begin
  FPeaksLock.Enter;
  try
    n := Length(FPeaks);
    SetLength(Result, n);
    for i := 0 to n - 1 do
      Result[i] := FPeaks[i];
  finally
    FPeaksLock.Leave;
  end;
end;

function TTrackItem.AnalyzeProgress: Single;
begin
  if FState = tsReady then
    Result := 1
  else if (FState = tsAnalyzing) and (DefaultPeakCount > 0) then begin
    Result := FFilledBuckets / DefaultPeakCount;
    // Never show 100% until ApplyDone — avoids "100% but still analyzing"
    if Result > 0.99 then
      Result := 0.99;
  end else
    Result := 0;
end;

procedure TTrackItem.Play;
begin
  StopPlay;
  FWaveOut := TDirectSoundOut.Create;
  FPlayer := TMPEGPlayer.Create;
  try
    FPlayer.LoadFromFile(FFileName);
    FPlayer.Play(FWaveOut);
  except
    FreeAndNil(FPlayer);
    FreeAndNil(FWaveOut);
    raise;
  end;
end;

procedure TTrackItem.StopPlay;
begin
  if Assigned(FPlayer) then begin
    try
      FPlayer.Stop;
    except
    end;
    FreeAndNil(FPlayer);
  end;
  FreeAndNil(FWaveOut);
end;

function TTrackItem.IsPlaying: Boolean;
begin
  Result := Assigned(FPlayer) and FPlayer.IsPlaying;
end;

function TTrackItem.HasPlayer: Boolean;
begin
  Result := Assigned(FPlayer);
end;

function TTrackItem.PositionSec: Integer;
begin
  if Assigned(FPlayer) then
    Result := FPlayer.Position
  else
    Result := 0;
end;

function TTrackItem.Progress: Single;
begin
  if (FDuration > 0) and Assigned(FPlayer) and FPlayer.IsPlaying then
    Result := FPlayer.Position / FDuration
  else
    Result := 0;
  if Result < 0 then Result := 0;
  if Result > 1 then Result := 1;
end;

{ TForm1 }

procedure TForm1.FormCreate(Sender: TObject);
begin
  Caption := 'WavePlayMP3 — playlist with waveforms';
  Color := clBtnFace;
  List.Style := lbOwnerDrawFixed;
  List.ItemHeight := ItemHeight;
  List.OnDrawItem := ListDrawItem;
  List.OnDblClick := ListDblClick;
  List.OnKeyDown := ListKeyDown;
  DragAcceptFiles(Handle, True);
  FActiveJobs := 0;
  FItemBmp := TBitmap.Create;
  FItemBmp.PixelFormat := pf24bit;
  Application.OnIdle := OnIdle;
  StatusBar.Caption := '  Drop MP3 files here · Double-click to play · Delete to remove';
end;

procedure TForm1.FormDestroy(Sender: TObject);
var
  i: Integer;
  t: TTrackItem;
begin
  Application.OnIdle := nil;
  StopAll;
  for i := List.Count - 1 downto 0 do begin
    t := TTrackItem(List.Items.Objects[i]);
    t.CancelAnalyze;
    t.Free;
  end;
  List.Clear;
  FreeAndNil(FItemBmp);
  Sleep(80);
end;

procedure TForm1.EnsureItemBmp(W, H: Integer);
begin
  if FItemBmp = nil then begin
    FItemBmp := TBitmap.Create;
    FItemBmp.PixelFormat := pf24bit;
  end;
  if (FItemBmp.Width <> W) or (FItemBmp.Height <> H) then begin
    FItemBmp.Width := W;
    FItemBmp.Height := H;
  end;
end;

procedure TForm1.StopAll;
var
  i: Integer;
  t: TTrackItem;
begin
  for i := 0 to List.Count - 1 do begin
    t := TTrackItem(List.Items.Objects[i]);
    if Assigned(t) then
      t.StopPlay;
  end;
end;

function TForm1.FormatDuration(Sec: Integer): string;
var
  H, M, S: Integer;
begin
  if Sec < 0 then Sec := 0;
  H := Sec div 3600;
  M := (Sec div 60) mod 60;
  S := Sec mod 60;
  if H > 0 then
    Result := Format('%d:%0.2d:%0.2d', [H, M, S])
  else
    Result := Format('%d:%0.2d', [M, S]);
end;

function TForm1.FindTrack(P: Pointer): TTrackItem;
var
  i: Integer;
begin
  Result := nil;
  if P = nil then
    Exit;
  for i := 0 to List.Count - 1 do
    if Pointer(List.Items.Objects[i]) = P then begin
      Result := TTrackItem(P);
      Exit;
    end;
end;

procedure TForm1.InvalidateTrack(t: TTrackItem);
var
  i: Integer;
  R: TRect;
begin
  if t = nil then
    Exit;
  for i := 0 to List.Count - 1 do
    if List.Items.Objects[i] = t then begin
      R := List.ItemRect(i);
      InvalidateRect(List.Handle, @R, False);
      Exit;
    end;
end;

procedure TForm1.WMWaveProgress(var Msg: TMessage);
var
  t: TTrackItem;
  Shared: PWaveJobResult;
  Snapshot: TBytes;
  Filled, Total, Dur, Br, i: Integer;
begin
  t := FindTrack(Pointer(Msg.WParam));
  if t = nil then
    Exit;

  // Read latest snapshot from shared block if still attached
  Shared := t.SharedPtr;
  Filled := Msg.LParam and $FFFF;
  Total := (Msg.LParam shr 16) and $FFFF;
  Dur := 0;
  Br := 0;
  SetLength(Snapshot, 0);

  if Shared <> nil then begin
    Shared.Lock.Enter;
    try
      Filled := Shared.Filled;
      Total := Shared.Total;
      Dur := Shared.ResultData.DurationSec;
      Br := Shared.ResultData.Bitrate;
      SetLength(Snapshot, Length(Shared.Snapshot));
      for i := 0 to High(Snapshot) do
        Snapshot[i] := Shared.Snapshot[i];
    finally
      Shared.Lock.Leave;
    end;
  end;

  t.ApplyProgress(Filled, Total, Snapshot, Dur, Br);
  InvalidateTrack(t);

  if FActiveJobs > 0 then
    StatusBar.Caption := Format('  Analyzing… %d file(s)  ·  %s %d%%',
      [FActiveJobs, t.DisplayName, Round(100 * t.AnalyzeProgress)]);
end;

procedure TForm1.WMWaveDone(var Msg: TMessage);
var
  t: TTrackItem;
  Shared: PWaveJobResult;
  R: TWaveAnalyzeResult;
begin
  t := FindTrack(Pointer(Msg.WParam));
  if t = nil then
    Exit;

  Shared := t.DetachShared;
  if Shared <> nil then begin
    Shared.Lock.Enter;
    try
      R := Shared.ResultData;
    finally
      Shared.Lock.Leave;
    end;
    FreeWaveJobResult(Shared);
  end else begin
    FillChar(R, SizeOf(R), 0);
    R.Success := False;
    R.ErrorMsg := 'Missing result';
  end;

  t.ApplyDone(R);
  InvalidateTrack(t);

  Dec(FActiveJobs);
  if FActiveJobs < 0 then
    FActiveJobs := 0;

  if t.State = tsReady then
    StatusBar.Caption := Format('  Ready: %s  (%s, %d KBps)',
      [t.DisplayName, FormatDuration(t.Duration), t.Bitrate div 1000])
  else
    StatusBar.Caption := Format('  Error: %s — %s', [t.DisplayName, t.ErrorMsg]);

  if FActiveJobs > 0 then
    StatusBar.Caption := Format('  Analyzing… %d file(s) remaining', [FActiveJobs]);
end;

procedure TForm1.AddFile(const FileName: string);
var
  t: TTrackItem;
  i: Integer;
  Job: TWaveAnalyzeJob;
  Shared: PWaveJobResult;
  Buckets: Integer;
begin
  if UpperCase(ExtractFileExt(FileName)) <> '.MP3' then
    Exit;
  for i := 0 to List.Count - 1 do
    if SameText(TTrackItem(List.Items.Objects[i]).FileName, FileName) then
      Exit;

  t := TTrackItem.Create(FileName);
  t.PrepareAnalyze;
  List.Items.AddObject(t.DisplayName, t);

  begin
    Buckets := List.ClientWidth - 16;          // waveform area width in pixels
    if Buckets < DefaultPeakCount then
      Buckets := DefaultPeakCount;
    if Buckets > 3840 then Buckets := 3840;    // 4K cap

    // or: Buckets := Screen.Width;
  end;
  Shared := CreateWaveJobResult(t, Buckets);
  Job := TWaveAnalyzeJob.Create(FileName, Buckets, Handle, Shared);
  t.AttachJob(Job, Shared);

  Inc(FActiveJobs);
  StatusBar.Caption := Format('  Analyzing… %d file(s)', [FActiveJobs]);
  Job.Start;
end;

procedure TForm1.OnIdle(Sender: TObject; var Done: Boolean);
var
  i: Integer;
  t: TTrackItem;
  AnyPlaying: Boolean;
begin
  // Only the playing row needs a progress-cursor redraw — never List.Invalidate
  // (that flashes every visible item).
  AnyPlaying := False;
  for i := 0 to List.Count - 1 do begin
    t := TTrackItem(List.Items.Objects[i]);
    if t.IsPlaying then begin
      InvalidateTrack(t);
      AnyPlaying := True;
    end else if t.HasPlayer and not t.IsPlaying then begin
      t.StopPlay;
      InvalidateTrack(t);
    end;
  end;
  if AnyPlaying then begin
    Done := False;
    Sleep(50);
  end else
    Done := True;
end;

procedure TForm1.WMDropFiles(var Msg: TMessage);
const
  MaxLen = 1024;
var
  Count, i, L: Integer;
  S: string;
begin
  Count := DragQueryFile(Msg.WParam, Cardinal(-1), nil, 0);
  for i := 0 to Count - 1 do begin
    SetLength(S, MaxLen);
    L := DragQueryFile(Msg.WParam, i, PChar(S), Length(S));
    SetLength(S, L);
    AddFile(S);
  end;
  DragFinish(Msg.WParam);
end;

procedure TForm1.DrawWaveform(Canvas: TCanvas; const R: TRect; const Peaks: TBytes;
  Progress, AnalyzeProg: Single; Selected: Boolean; Analyzing: Boolean);
var
  i, n, x, midY, h, amp, x1, x2, filled: Integer;
  WaveR: TRect;
  BarColor, BackColor, ProgColor, PendColor: TColor;
begin
  WaveR := R;
  InflateRect(WaveR, -2, -2);

  if Selected then
    BackColor := $00F5E6C8
  else
    BackColor := $00F0F0F0;
  Canvas.Brush.Color := BackColor;
  Canvas.FillRect(WaveR);

  n := Length(Peaks);
  if n < 2 then
    Exit;

  midY := (WaveR.Top + WaveR.Bottom) div 2;
  h := (WaveR.Bottom - WaveR.Top) div 2 - 2;
  if h < 4 then
    h := 4;

  if Selected then
    BarColor := $00C07020
  else
    BarColor := $00808080;
  ProgColor := $0020A040;
  PendColor := $00D0D0D0;

  if Analyzing then
    filled := Round(AnalyzeProg * n)
  else
    filled := n;

  for i := 0 to n - 1 do begin
    x1 := WaveR.Left + (i * (WaveR.Right - WaveR.Left)) div n;
    x2 := WaveR.Left + ((i + 1) * (WaveR.Right - WaveR.Left)) div n;
    if x2 <= x1 then
      x2 := x1 + 1;

    if i >= filled then begin
      Canvas.Brush.Color := PendColor;
      Canvas.Pen.Color := PendColor;
      Canvas.FillRect(Rect(x1, midY - 1, x2, midY + 1));
      Continue;
    end;

    amp := (Integer(Peaks[i]) * h) div 255;
    if amp < 1 then
      amp := 1;

    if (not Analyzing) and (Progress > 0) and (i / n <= Progress) then
      Canvas.Brush.Color := ProgColor
    else if Analyzing then
      Canvas.Brush.Color := $00A06010
    else
      Canvas.Brush.Color := BarColor;
    Canvas.Pen.Color := Canvas.Brush.Color;
    Canvas.FillRect(Rect(x1, midY - amp, x2, midY + amp));
  end;

  Canvas.Pen.Color := $00A0A0A0;
  Canvas.MoveTo(WaveR.Left, midY);
  Canvas.LineTo(WaveR.Right, midY);

  if Analyzing and (AnalyzeProg > 0) and (AnalyzeProg < 1) then begin
    x := WaveR.Left + Round(AnalyzeProg * (WaveR.Right - WaveR.Left));
    Canvas.Pen.Color := clNavy;
    Canvas.Pen.Width := 2;
    Canvas.MoveTo(x, WaveR.Top);
    Canvas.LineTo(x, WaveR.Bottom);
    Canvas.Pen.Width := 1;
  end else if (Progress > 0) and (Progress < 1) then begin
    x := WaveR.Left + Round(Progress * (WaveR.Right - WaveR.Left));
    Canvas.Pen.Color := clRed;
    Canvas.Pen.Width := 2;
    Canvas.MoveTo(x, WaveR.Top);
    Canvas.LineTo(x, WaveR.Bottom);
    Canvas.Pen.Width := 1;
  end;
end;

procedure TForm1.ListDrawItem(Control: TWinControl; Index: Integer;
  Rect: TRect; State: TOwnerDrawState);
var
  t: TTrackItem;
  Local, TextR, WaveR: TRect;
  Title, Info: string;
  Selected: Boolean;
  BG: TColor;
  Peaks: TBytes;
  W, H: Integer;
  C: TCanvas;
begin
  if (Index < 0) or (Index >= List.Count) then
    Exit;
  t := TTrackItem(List.Items.Objects[Index]);
  Selected := odSelected in State;

  W := Rect.Right - Rect.Left;
  H := Rect.Bottom - Rect.Top;
  if (W <= 0) or (H <= 0) then
    Exit;
  EnsureItemBmp(W, H);
  C := FItemBmp.Canvas;
  Local := Classes.Rect(0, 0, W, H);

  if Selected then
    BG := clHighlight
  else if Odd(Index) then
    BG := $00F8F8F8
  else
    BG := clWindow;

  C.Brush.Color := BG;
  C.FillRect(Local);

  TextR := Local;
  TextR.Bottom := TextR.Top + TextBandHeight;
  InflateRect(TextR, -WavePadding, -2);

  case t.State of
    tsAnalyzing: begin
      Title := t.DisplayName;
      if t.Duration > 0 then
        Info := Format('analyzing… %d%%  ·  %s',
          [Round(100 * t.AnalyzeProgress), FormatDuration(t.Duration)])
      else
        Info := Format('analyzing… %d%%', [Round(100 * t.AnalyzeProgress)]);
    end;
    tsError: begin
      Title := t.DisplayName;
      Info := 'error: ' + t.ErrorMsg;
    end;
    else begin
      Title := t.DisplayName;
      if t.IsPlaying then
        Info := Format('%s / %s  ·  %d KBps  ·  PLAYING',
          [FormatDuration(t.PositionSec), FormatDuration(t.Duration),
           t.Bitrate div 1000])
      else if t.Duration > 0 then
        Info := Format('%s  ·  %d KBps',
          [FormatDuration(t.Duration), t.Bitrate div 1000])
      else
        Info := '';
    end;
  end;

  C.Font.Assign(List.Font);
  if Selected then
    C.Font.Color := clHighlightText
  else
    C.Font.Color := clWindowText;
  C.Font.Style := [fsBold];
  C.Brush.Style := bsClear;
  C.TextOut(TextR.Left, TextR.Top, Title);

  C.Font.Style := [];
  if Selected then
    C.Font.Color := clHighlightText
  else
    C.Font.Color := clGrayText;
  C.TextOut(TextR.Right - C.TextWidth(Info) - 4, TextR.Top, Info);

  WaveR := Local;
  WaveR.Top := Local.Top + TextBandHeight;
  InflateRect(WaveR, -WavePadding, -4);

  Peaks := t.GetPeaksCopy;
  if (t.State = tsReady) or (t.State = tsAnalyzing) then
    DrawWaveform(C, WaveR, Peaks, t.Progress, t.AnalyzeProgress,
      Selected, t.State = tsAnalyzing)
  else if t.State = tsError then begin
    C.Brush.Color := $00E0E0FF;
    C.FillRect(WaveR);
  end;

  if Selected then begin
    C.Brush.Style := bsClear;
    C.Pen.Color := clHighlight;
    C.Rectangle(Local);
  end;

  // One blit to the list — avoids intermediate flicker on the control DC
  BitBlt(List.Canvas.Handle, Rect.Left, Rect.Top, W, H,
    C.Handle, 0, 0, SRCCOPY);
end;

procedure TForm1.ListDblClick(Sender: TObject);
var
  t: TTrackItem;
begin
  if List.ItemIndex < 0 then
    Exit;
  t := TTrackItem(List.Items.Objects[List.ItemIndex]);

  // Allow play as soon as duration is known (header read), even if wave still builds
  if (t.State = tsError) and (t.Duration <= 0) then
    Exit;
  if (t.State = tsAnalyzing) and (t.Duration <= 0) then begin
    StatusBar.Caption := '  Reading header…';
    Exit;
  end;

  if t.IsPlaying then begin
    t.StopPlay;
    StatusBar.Caption := Format('  Stopped: %s', [t.DisplayName]);
    InvalidateTrack(t);
  end else begin
    StopAll;
    try
      t.Play;
      StatusBar.Caption := Format('  Playing: %s', [t.DisplayName]);
    except
      on E: Exception do
        StatusBar.Caption := Format('  Play error: %s', [E.Message]);
    end;
    InvalidateTrack(t);
  end;
end;

procedure TForm1.ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  t: TTrackItem;
  idx: Integer;
begin
  if Key = VK_DELETE then begin
    idx := List.ItemIndex;
    if idx < 0 then Exit;
    t := TTrackItem(List.Items.Objects[idx]);
    t.CancelAnalyze;
    t.StopPlay;
    t.Free;
    List.Items.Delete(idx);
    if List.Count > 0 then begin
      if idx >= List.Count then
        idx := List.Count - 1;
      List.ItemIndex := idx;
    end;
    Key := 0;
  end else if (Key = VK_RETURN) or (Key = VK_SPACE) then begin
    ListDblClick(Sender);
    Key := 0;
  end;
end;

end.
