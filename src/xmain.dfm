object Form1: TForm1
  Left = 329
  Top = 296
  Caption = 'PlayMP3'
  ClientHeight = 204
  ClientWidth = 190
  Color = clSkyBlue
  Font.Charset = ANSI_CHARSET
  Font.Color = clBlue
  Font.Height = -11
  Font.Name = 'Arial'
  Font.Style = [fsBold]
  FormStyle = fsStayOnTop
  ShowHint = True
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  DesignSize = (
    190
    204)
  TextHeight = 14
  object Bevel1: TBevel
    Left = 0
    Top = 0
    Width = 190
    Height = 204
    Align = alClient
    Style = bsRaised
    ExplicitWidth = 198
    ExplicitHeight = 130
  end
  object PlayList: TListBox
    Left = 8
    Top = 8
    Width = 164
    Height = 190
    Anchors = [akLeft, akTop, akRight, akBottom]
    ItemHeight = 14
    TabOrder = 0
  end
end
