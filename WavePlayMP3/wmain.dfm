object Form1: TForm1
  Left = 280
  Top = 160
  Caption = 'WavePlayMP3'
  ClientHeight = 480
  ClientWidth = 640
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -12
  Font.Name = 'Segoe UI'
  Font.Style = []
  Position = poScreenCenter
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  TextHeight = 15
  object List: TListBox
    Left = 0
    Top = 0
    Width = 640
    Height = 452
    Style = lbOwnerDrawFixed
    Align = alClient
    ItemHeight = 72
    TabOrder = 0
    OnDblClick = ListDblClick
    OnDrawItem = ListDrawItem
    OnKeyDown = ListKeyDown
  end
  object StatusBar: TPanel
    Left = 0
    Top = 452
    Width = 640
    Height = 28
    Align = alBottom
    Alignment = taLeftJustify
    BevelOuter = bvNone
    Caption = '  Drop MP3 files here'
    ParentBackground = False
    TabOrder = 1
  end
end
