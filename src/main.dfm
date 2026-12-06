object Form1: TForm1
  Left = 406
  Top = 305
  BorderStyle = bsNone
  Caption = 'PlayMP3'
  ClientHeight = 32
  ClientWidth = 153
  Color = clSkyBlue
  Font.Charset = ANSI_CHARSET
  Font.Color = clBlue
  Font.Height = -11
  Font.Name = 'Arial'
  Font.Style = [fsBold]
  FormStyle = fsStayOnTop
  OldCreateOrder = False
  PopupMenu = PopupMenu1
  ShowHint = True
  OnCreate = FormCreate
  DesignSize = (
    153
    32)
  PixelsPerInch = 96
  TextHeight = 14
  object Bevel1: TBevel
    Left = 0
    Top = 0
    Width = 153
    Height = 32
    Align = alClient
    Style = bsRaised
  end
  object Label1: TLabel
    Left = 1
    Top = 1
    Width = 151
    Height = 14
    Anchors = [akLeft, akTop, akRight]
    AutoSize = False
    Caption = ' MP3 Player'
    Color = clGradientActiveCaption
    Font.Charset = ANSI_CHARSET
    Font.Color = clWhite
    Font.Height = -11
    Font.Name = 'Arial'
    Font.Style = [fsBold]
    ParentColor = False
    ParentFont = False
    OnMouseDown = Label1MouseDown
    OnMouseMove = Label1MouseMove
    OnMouseUp = Label1MouseUp
  end
  object Label2: TLabel
    Left = 138
    Top = 0
    Width = 14
    Height = 14
    Alignment = taCenter
    Anchors = [akTop, akRight]
    AutoSize = False
    Caption = 'X'
    Transparent = True
    Layout = tlCenter
    OnClick = Label2Click
  end
  object Label3: TLabel
    Left = 126
    Top = 0
    Width = 14
    Height = 14
    Alignment = taCenter
    Anchors = [akTop, akRight]
    AutoSize = False
    Caption = '-'
    Transparent = True
    Layout = tlCenter
    OnClick = Label3Click
  end
  object Label4: TLabel
    Left = 8
    Top = 16
    Width = 137
    Height = 14
    AutoSize = False
    Caption = '--:--'
    ParentShowHint = False
    ShowHint = False
    OnMouseDown = Label4MouseDown
  end
  object PopupMenu1: TPopupMenu
    AutoHotkeys = maManual
    Left = 96
  end
end
