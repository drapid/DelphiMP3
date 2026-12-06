(*
 *  File:     $RCSfile: FileMapStreams.pas,v $
 *  Revision: $Revision: 1.1.1.1 $
 *  Version : $Id: FileMapStreams.pas,v 1.1.1.1 2003/08/17 12:57:22 tothpaul Exp $
 *  Author:   $Author: tothpaul $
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
unit FileMapStreams;

interface

uses
  Windows, Classes, SysUtils;

type
  TFileMapStream = class(TCustomMemoryStream)
  private
    fFile: THandle;
    fMap : THandle;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;
  end;

implementation

constructor TFileMapStream.Create(const FileName: String);
var
  SizeLow, SizeHigh: DWORD;
  Size64: UInt64;
  Base: Pointer;
begin
  inherited Create;
  fFile := CreateFile(PChar(FileName), GENERIC_READ,
    FILE_SHARE_READ, nil, OPEN_EXISTING,
    FILE_ATTRIBUTE_NORMAL or FILE_FLAG_SEQUENTIAL_SCAN, 0);
  if fFile = INVALID_HANDLE_VALUE then
    raise Exception.Create('Unable to open ' + FileName);

  SizeLow := GetFileSize(fFile, @SizeHigh);
  if (SizeLow = INVALID_FILE_SIZE) and (GetLastError <> NO_ERROR) then begin
    CloseHandle(fFile);
    raise Exception.Create('Cannot get size of ' + FileName);
  end;
  Size64 := (UInt64(SizeHigh) shl 32) or SizeLow;
  if Size64 = 0 then begin
    CloseHandle(fFile);
    raise Exception.Create('Empty file ' + FileName);
  end;
  { TCustomMemoryStream uses NativeInt size — cap at 2GB-1 for 32-bit;
    on 64-bit NativeInt can hold large maps. }
  if Size64 > UInt64(High(NativeInt)) then
    Size64 := UInt64(High(NativeInt));

  fMap := CreateFileMapping(fFile, nil, PAGE_READONLY, 0, 0, nil);
  if fMap = 0 then begin
    CloseHandle(fFile);
    raise Exception.Create('Cannot map file ' + FileName);
  end;

  Base := MapViewOfFile(fMap, FILE_MAP_READ, 0, 0, 0);
  if Base = nil then begin
    CloseHandle(fMap);
    CloseHandle(fFile);
    raise Exception.Create('Cannot view file ' + FileName);
  end;

  SetPointer(Base, NativeInt(Size64));
  Position := 0;
end;

destructor TFileMapStream.Destroy;
begin
  if Memory <> nil then
    UnmapViewOfFile(Memory);
  if fMap <> 0 then
    CloseHandle(fMap);
  if (fFile <> 0) and (fFile <> INVALID_HANDLE_VALUE) then
    CloseHandle(fFile);
  inherited;
end;

end.
