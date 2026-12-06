(*
 *  File:     $RCSfile: Shared.pas,v $
 *  Revision: $Revision: 1.1.1.1 $
 *  Version : $Id: Shared.pas,v 1.1.1.1 2002/04/21 12:57:22 fobmagog Exp $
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
unit Shared;

interface

type
  PSingleArray = ^TSingleArray;
  // Open array for pointer-based indexing (actual memory comes from allocation).
  // Large upper bound prevents {$R+} range checks on indexed access.
  // Do NOT allocate an instance of this type — only use via PSingleArray.
  TSingleArray = array[0..$00FFFFFF] of Single;

  TChannels = (Both, Left, Right, Downmix);

implementation

end.
