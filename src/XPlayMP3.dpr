program XPlayMP3;

uses
  Forms,
  xmain in 'xmain.pas' {Form1},
  WaveOut in 'WaveOut.pas',
  DirectSoundOut in 'DirectSoundOut.pas';

{$R *.res}

begin
  Application.Initialize;
  Application.CreateForm(TForm1, Form1);
  Application.Run;
end.
