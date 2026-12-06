program WavePlayMP3;

uses
  Forms,
  wmain in 'wmain.pas' {Form1},
  PeakBuffer in 'PeakBuffer.pas',
  WaveAnalyzer in 'WaveAnalyzer.pas',
  DirectSoundOut in 'DirectSoundOut.pas',
  WaveOut in 'WaveOut.pas';

{$R *.res}

begin
  Application.Initialize;
  Application.Title := 'WavePlayMP3';
  Application.CreateForm(TForm1, Form1);
  Application.Run;
end.
