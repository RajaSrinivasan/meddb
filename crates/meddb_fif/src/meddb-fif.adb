with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Conversion;
with Interfaces;

with Meddb.Zlib;

package body Meddb.Fif is

   use Ada.Strings.Unbounded;
   use Ada.Streams;
   use Interfaces;
   use type Zlib.Bytes_Access;

   Zero : Long_Float := 0.0 with Volatile;
   pragma Warnings (Off, Zero);
   function NaN return Long_Float is (0.0 / Zero);

   --  Tag kinds, block kinds and data types (mne/_fiff/constants.py)
   K_File_Id      : constant := 100;
   K_Block_Start  : constant := 104;
   K_Block_End    : constant := 105;
   K_Nchan        : constant := 200;
   K_Sfreq        : constant := 201;
   K_Ch_Info      : constant := 203;
   K_Meas_Date    : constant := 204;
   K_Comment      : constant := 206;  --  also FIFF_DESCRIPTION
   K_First_Sample : constant := 208;
   K_Experimenter : constant := 212;
   K_Lowpass      : constant := 219;
   K_Highpass     : constant := 223;
   K_Line_Freq    : constant := 235;
   K_Ch_Kind      : constant := 252;
   K_Ch_Range     : constant := 253;
   K_Ch_Cal       : constant := 254;
   K_Ch_Unit      : constant := 256;
   K_Ch_Unit_Mul  : constant := 257;
   K_Ch_Dacq_Name : constant := 258;
   K_Ch_Coil_Type : constant := 350;
   K_Data_Buffer  : constant := 300;
   K_Data_Skip    : constant := 301;
   K_Skip_Samp    : constant := 303;
   K_Ref_Role     : constant := 115;
   K_Ref_File_Num : constant := 117;
   K_Ref_Name     : constant := 118;
   K_Name_List    : constant := 3507;
   K_Baseline_Min : constant := 3568;
   K_Baseline_Max : constant := 3569;

   B_Meas        : constant := 100;
   B_Meas_Info   : constant := 101;
   B_Raw         : constant := 102;
   B_Processed   : constant := 103;
   B_Evoked      : constant := 104;
   B_Continuous  : constant := 112;
   B_Ch_Info     : constant := 113;
   B_Ref         : constant := 118;
   B_Ias_Raw     : constant := 119;
   B_Proj_Item   : constant := 314;
   B_Bads        : constant := 359;
   B_Annotations : constant := 3810;

   T_Short     : constant := 2;
   T_Int       : constant := 3;
   T_Float     : constant := 4;
   T_Double    : constant := 5;
   T_String    : constant := 10;
   T_Dau16     : constant := 16;
   T_Ch_Struct : constant := 30;
   T_Id_Struct : constant := 31;

   --  find_events scans the whole stim channel; above this much sample
   --  data it only scans the loaded window.
   Event_Scan_Limit : constant Long_Long_Integer := 2 * 1024 ** 3;
   Gzip_Limit       : constant := 2 * 1024 ** 3;

   function To_F32 is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);
   function To_F64 is new Ada.Unchecked_Conversion (Unsigned_64, IEEE_Float_64);
   function To_I16 is new Ada.Unchecked_Conversion (Unsigned_16, Integer_16);
   function To_I32 is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);

   --  big-endian decoding from a Stream_Element_Array at a 0-based offset
   function BE (B : Stream_Element_Array; Off, N : Natural) return Unsigned_64 is
      V : Unsigned_64 := 0;
   begin
      for K in 0 .. N - 1 loop
         V := Shift_Left (V, 8) or
           Unsigned_64 (B (B'First + Stream_Element_Offset (Off + K)));
      end loop;
      return V;
   end BE;

   function I32 (B : Stream_Element_Array; Off : Natural) return Long_Long_Integer is
     (Long_Long_Integer (To_I32 (Unsigned_32 (BE (B, Off, 4)))));
   function F32 (B : Stream_Element_Array; Off : Natural) return Long_Float is
     (Long_Float (To_F32 (Unsigned_32 (BE (B, Off, 4)))));
   function F64 (B : Stream_Element_Array; Off : Natural) return Long_Float is
     (Long_Float (To_F64 (BE (B, Off, 8))));

   function Value_At (B : Stream_Element_Array; Off : Natural; Typ : Integer) return Long_Float is
   begin
      case Typ is
         when T_Short | T_Dau16 =>
            return Long_Float (To_I16 (Unsigned_16 (BE (B, Off, 2))));
         when T_Int =>
            return Long_Float (I32 (B, Off));
         when T_Float =>
            return F32 (B, Off);
         when others =>
            return F64 (B, Off);
      end case;
   end Value_At;

   function Type_Bytes (Typ : Integer) return Natural is
     (case Typ is
         when T_Short | T_Dau16 => 2,
         when T_Int | T_Float => 4,
         when T_Double => 8,
         when others => 0);

   function Type_Name (Typ : Integer) return String is
     (case Typ is
         when T_Short => "short",
         when T_Dau16 => "dau_pack16",
         when T_Int => "int",
         when T_Float => "float",
         when T_Double => "double",
         when others => "type" & Integer'Image (Typ));

   --  FIF strings are ISO 8859-1; convert to UTF-8 and stop at a NUL.
   function Latin1 (B : Stream_Element_Array) return String is
      R : Unbounded_String;
   begin
      for E of B loop
         exit when E = 0;
         if E < 128 then
            Append (R, Character'Val (E));
         else
            Append (R, Character'Val (16#C0# or Shift_Right (Unsigned_8 (E), 6)));
            Append (R, Character'Val (16#80# or (Unsigned_8 (E) and 16#3F#)));
         end if;
      end loop;
      return To_String (R);
   end Latin1;

   ---------------------------------------------------------------------------
   --  A FIF source: a plain file read on demand, or a .fif.gz inflated
   --  into memory.

   type Source is limited record
      File : Stream_IO.File_Type;
      Mem  : Zlib.Bytes_Access;
      Size : Long_Long_Integer := 0;
   end record;

   procedure Open (S : in out Source; Path : String) is
      Gz : constant Boolean := Path'Length > 3
        and then Path (Path'Last - 2 .. Path'Last) = ".gz";
   begin
      if Gz then
         if not Ada.Directories.Exists (Path) then
            raise Meddb.Error with "cannot open " & Path;
         end if;
         S.Mem := Zlib.Gunzip_File (Path, Gzip_Limit);
         S.Size := Long_Long_Integer (S.Mem'Length);
      else
         begin
            Stream_IO.Open (S.File, Stream_IO.In_File, Path);
         exception
            when Stream_IO.Name_Error | Stream_IO.Use_Error =>
               raise Meddb.Error with "cannot open " & Path;
         end;
         S.Size := Long_Long_Integer (Stream_IO.Size (S.File));
      end if;
   end Open;

   procedure Close (S : in out Source) is
   begin
      if S.Mem /= null then
         Zlib.Free (S.Mem);
      end if;
      if Stream_IO.Is_Open (S.File) then
         Stream_IO.Close (S.File);
      end if;
   end Close;

   procedure Read_Into (S : Source; Offset : Long_Long_Integer; Buf : out Stream_Element_Array) is
      Last : Stream_Element_Offset;
   begin
      if Offset < 0 or else Offset + Long_Long_Integer (Buf'Length) > S.Size then
         raise Meddb.Error with "FIF: read past the end of the file at byte" &
           Long_Long_Integer'Image (Offset);
      end if;
      if Buf'Length = 0 then
         return;
      end if;
      if S.Mem /= null then
         Buf := S.Mem (S.Mem'First + Stream_Element_Offset (Offset) ..
                       S.Mem'First + Stream_Element_Offset (Offset) + Buf'Length - 1);
      else
         Stream_IO.Set_Index (S.File, Stream_IO.Positive_Count (Offset + 1));
         Stream_IO.Read (S.File, Buf, Last);
         if Last /= Buf'Last then
            raise Meddb.Error with "FIF: short read";
         end if;
      end if;
   end Read_Into;

   function Read_At (S : Source; Offset : Long_Long_Integer; N : Natural) return Stream_Element_Array is
      Buf : Stream_Element_Array (1 .. Stream_Element_Offset (N));
   begin
      Read_Into (S, Offset, Buf);
      return Buf;
   end Read_At;
   ---------------------------------------------------------------------------
   --  What one file contributes

   type Ch_Info is record
      Name      : Unbounded_String;
      Kind      : Integer := 0;
      Rng       : Long_Float := 1.0;
      Cal       : Long_Float := 1.0;
      Coil      : Integer := 0;
      Unit      : Integer := 0;
      Unit_Mul  : Integer := 0;
   end record;
   package Ch_Vectors is new Ada.Containers.Vectors (Positive, Ch_Info);

   type Segment is record
      File    : Positive := 1;      --  part of a split recording
      Pos     : Long_Long_Integer := -1;  --  data offset, -1 for a skip
      Typ     : Integer := 0;
      First   : Long_Long_Integer := 0;   --  first sample, from the recording start
      Count   : Long_Long_Integer := 0;
   end record;
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, Segment);

   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);
   package Name_Vectors renames Types.String_Vectors;

   type Part is record
      Nchan        : Integer := -1;
      Sfreq        : Long_Float := -1.0;
      Chans        : Ch_Vectors.Vector;
      Ext          : Ch_Vectors.Vector;      --  FIFFB_CH_INFO overrides
      Ext_Set      : Ch_Vectors.Vector;      --  which fields were present
      Has_Date     : Boolean := False;
      Date_Sec     : Long_Long_Integer := 0;
      Date_Usec    : Long_Long_Integer := 0;
      Lowpass      : Long_Float := -1.0;
      Highpass     : Long_Float := -1.0;
      Line_Freq    : Long_Float := -1.0;
      Description  : Unbounded_String;
      Experimenter : Unbounded_String;
      Bads         : Name_Vectors.Vector;
      Ann_Onset    : Float_Vectors.Vector;
      Ann_End      : Float_Vectors.Vector;
      Ann_Desc     : Name_Vectors.Vector;
      Ann_Orig     : Boolean := False;
      Ann_Orig_S   : Long_Float := 0.0;
      Has_Annot    : Boolean := False;
      Raw_Kind     : Integer := 0;
      First_Samp   : Long_Long_Integer := 0;
      Segments     : Segment_Vectors.Vector;
      Samples      : Long_Long_Integer := 0;
      Skip_Samp    : Long_Long_Integer := 0;
      Next_Name    : Unbounded_String;
      Next_Num     : Long_Long_Integer := -1;
      Projs        : Natural := 0;
      Other_Blocks : Unbounded_String;
      Truncated_At : Long_Long_Integer := -1;
      Buffers      : Natural := 0;
      Types_Seen   : Unbounded_String;
   end record;

   package Int_Vectors is new Ada.Containers.Vectors (Positive, Integer);

   function Block_Name (K : Integer) return String is
     (case K is
         when B_Meas => "meas",
         when B_Meas_Info => "meas_info",
         when B_Raw => "raw_data",
         when B_Processed => "processed_data",
         when B_Evoked => "evoked",
         when B_Continuous => "continuous_data",
         when B_Ias_Raw => "ias_raw_data",
         when others => "block" & Integer'Image (K));

   --  Split "a:b{COLON}c" as MNE's _safe_read_name_list does.
   function Split_Names (S : String) return Name_Vectors.Vector is
      R     : Name_Vectors.Vector;
      Start : Positive := S'First;
      function Unescape (X : String) return String is
         I : constant Natural := Ada.Strings.Fixed.Index (X, "{COLON}");
      begin
         if I = 0 then
            return X;
         end if;
         return X (X'First .. I - 1) & ":" & Unescape (X (I + 7 .. X'Last));
      end Unescape;
   begin
      if S = "" then
         return R;
      end if;
      for I in S'Range loop
         if S (I) = ':' then
            R.Append (To_Unbounded_String (Unescape (S (Start .. I - 1))));
            Start := I + 1;
         end if;
      end loop;
      R.Append (To_Unbounded_String (Unescape (S (Start .. S'Last))));
      return R;
   end Split_Names;

   procedure Scan
     (S     : Source;
      Path  : String;
      File  : Positive;
      P     : in out Part;
      Start : Long_Long_Integer)   --  sample index of this part's first buffer
   is
      Stack     : Int_Vectors.Vector;
      Pos       : Long_Long_Integer := 0;
      Tags      : Long_Long_Integer := 0;
      Ext_Index : Natural := 0;
      Ref_Role  : Long_Long_Integer := 0;
      Ref_Name  : Unbounded_String;
      Ref_Num   : Long_Long_Integer := -1;
      Got_Buf   : Boolean := False;
      First_Skip : Long_Long_Integer := 0;
      N_Skip    : Long_Long_Integer := 0;
      Sample    : Long_Long_Integer := Start;

      function Top (Depth : Natural := 0) return Integer is
        (if Natural (Stack.Length) > Depth
         then Stack (Stack.Last_Index - Depth) else 0);

      function Data (Pos_Data : Long_Long_Integer; Size : Long_Long_Integer) return Stream_Element_Array is
      begin
         if Size > 16 * 1024 * 1024 then
            raise Meddb.Error with "FIF: implausible tag size" & Long_Long_Integer'Image (Size);
         end if;
         return Read_At (S, Pos_Data, Natural (Size));
      end Data;

      function Int_Of (D : Stream_Element_Array) return Long_Long_Integer is
        (if D'Length >= 4 then I32 (D, 0) else 0);

      function Float_Of (D : Stream_Element_Array; Typ : Integer) return Long_Float is
        (if Typ = T_Double and then D'Length >= 8 then F64 (D, 0)
         elsif Typ = T_Float and then D'Length >= 4 then F32 (D, 0)
         elsif Typ = T_Int and then D'Length >= 4 then Long_Float (I32 (D, 0))
         else -1.0);

      procedure Note_Type (Typ : Integer) is
         Name : constant String := Type_Name (Typ);
      begin
         if Index (P.Types_Seen, Name) = 0 then
            if P.Types_Seen /= "" then
               Append (P.Types_Seen, "/");
            end if;
            Append (P.Types_Seen, Name);
         end if;
      end Note_Type;

      procedure Ch_Struct (D : Stream_Element_Array; C : out Ch_Info) is
      begin
         if D'Length < 96 then
            raise Meddb.Error with "FIF: short channel info record";
         end if;
         C.Kind := Integer (I32 (D, 8));
         C.Rng := F32 (D, 12);
         C.Cal := F32 (D, 16);
         C.Coil := Integer (I32 (D, 20));
         C.Unit := Integer (I32 (D, 72));
         C.Unit_Mul := Integer (I32 (D, 76));
         C.Name := To_Unbounded_String (Latin1 (D (D'First + 80 .. D'First + 95)));
      end Ch_Struct;
   begin
      loop
         if Pos + 16 > S.Size then
            if Pos < S.Size then
               P.Truncated_At := Pos;
            end if;
            exit;
         end if;
         Tags := Tags + 1;
         if Tags > S.Size / 16 + 1 then
            raise Meddb.Error with Path & ": FIF tag chain loops";
         end if;
         declare
            H     : constant Stream_Element_Array := Read_At (S, Pos, 16);
            Kind  : constant Integer := Integer (I32 (H, 0));
            Typ   : constant Integer := Integer (I32 (H, 4));
            Size  : constant Long_Long_Integer := I32 (H, 8);
            Next  : constant Long_Long_Integer := I32 (H, 12);
            DPos  : constant Long_Long_Integer := Pos + 16;
         begin
            if Tags = 1 and then (Kind /= K_File_Id or else Typ /= T_Id_Struct or else Size /= 20) then
               raise Meddb.Error with Path & " is not a FIF file (no file id tag)";
            end if;
            if Size < 0 then
               raise Meddb.Error with Path & ": negative FIF tag size at byte" &
                 Long_Long_Integer'Image (Pos);
            end if;
            if DPos + Size > S.Size then
               P.Truncated_At := Pos;
               exit;
            end if;

            if Kind = K_Block_Start then
               declare
                  B : constant Integer := Integer (Int_Of (Data (DPos, Size)));
               begin
                  if B = B_Ch_Info and then Top = B_Meas_Info then
                     Ext_Index := Ext_Index + 1;
                     P.Ext.Append ((others => <>));
                     P.Ext_Set.Append ((Kind => 0, Coil => 0, Unit => 0, Unit_Mul => 0,
                                        Rng => 0.0, Cal => 0.0, Name => Null_Unbounded_String));
                  elsif B = B_Ref then
                     Ref_Role := 0;
                     Ref_Name := Null_Unbounded_String;
                     Ref_Num := -1;
                  elsif B = B_Proj_Item then
                     P.Projs := P.Projs + 1;
                  elsif B in B_Raw | B_Continuous | B_Ias_Raw then
                     if P.Raw_Kind = 0 then
                        P.Raw_Kind := B;
                     end if;
                  elsif B = B_Annotations then
                     P.Has_Annot := True;
                  elsif B in B_Evoked | B_Processed then
                     if Index (P.Other_Blocks, Block_Name (B)) = 0 then
                        Append (P.Other_Blocks, " " & Block_Name (B));
                     end if;
                  end if;
                  Stack.Append (B);
               end;
            elsif Kind = K_Block_End then
               if Top = B_Ref and then Ref_Role = 2 then
                  P.Next_Name := Ref_Name;
                  P.Next_Num := Ref_Num;
               end if;
               if not Stack.Is_Empty then
                  Stack.Delete_Last;
               end if;
            elsif Top = B_Meas_Info then
               case Kind is
                  when K_Nchan =>
                     P.Nchan := Integer (Int_Of (Data (DPos, Size)));
                  when K_Sfreq =>
                     P.Sfreq := Float_Of (Data (DPos, Size), Typ);
                  when K_Ch_Info =>
                     if Typ = T_Ch_Struct then
                        declare
                           C : Ch_Info;
                        begin
                           Ch_Struct (Data (DPos, Size), C);
                           P.Chans.Append (C);
                        end;
                     end if;
                  when K_Meas_Date =>
                     declare
                        D : constant Stream_Element_Array := Data (DPos, Size);
                     begin
                        if D'Length >= 4 then
                           P.Has_Date := True;
                           P.Date_Sec := I32 (D, 0);
                           P.Date_Usec := (if D'Length >= 8 then I32 (D, 4) else 0);
                        end if;
                     end;
                  when K_Lowpass =>
                     P.Lowpass := Float_Of (Data (DPos, Size), Typ);
                  when K_Highpass =>
                     P.Highpass := Float_Of (Data (DPos, Size), Typ);
                  when K_Line_Freq =>
                     P.Line_Freq := Float_Of (Data (DPos, Size), Typ);
                  when K_Comment =>
                     if Typ = T_String then
                        P.Description := To_Unbounded_String (Latin1 (Data (DPos, Size)));
                     end if;
                  when K_Experimenter =>
                     if Typ = T_String then
                        P.Experimenter := To_Unbounded_String (Latin1 (Data (DPos, Size)));
                     end if;
                  when others =>
                     null;
               end case;

            elsif Top = B_Ch_Info and then Top (1) = B_Meas_Info and then Ext_Index > 0 then
               declare
                  E   : Ch_Info := P.Ext (Ext_Index);
                  Set : Ch_Info := P.Ext_Set (Ext_Index);
                  D   : constant Stream_Element_Array := Data (DPos, Size);
               begin
                  case Kind is
                     when K_Ch_Dacq_Name =>
                        E.Name := To_Unbounded_String (Latin1 (D));
                        Set.Name := To_Unbounded_String ("y");
                     when K_Ch_Kind =>
                        E.Kind := Integer (Int_Of (D));
                        Set.Kind := 1;
                     when K_Ch_Range =>
                        E.Rng := Float_Of (D, Typ);
                        Set.Rng := 1.0;
                     when K_Ch_Cal =>
                        E.Cal := Float_Of (D, Typ);
                        Set.Cal := 1.0;
                     when K_Ch_Coil_Type =>
                        E.Coil := Integer (Int_Of (D));
                        Set.Coil := 1;
                     when K_Ch_Unit =>
                        E.Unit := Integer (Int_Of (D));
                        Set.Unit := 1;
                     when K_Ch_Unit_Mul =>
                        E.Unit_Mul := Integer (Int_Of (D));
                        Set.Unit_Mul := 1;
                     when others =>
                        null;
                  end case;
                  P.Ext.Replace_Element (Ext_Index, E);
                  P.Ext_Set.Replace_Element (Ext_Index, Set);
               end;

            elsif Top = B_Bads and then Kind = K_Name_List and then Typ = T_String then
               P.Bads := Split_Names (Latin1 (Data (DPos, Size)));

            elsif Top = B_Annotations then
               declare
                  D : constant Stream_Element_Array := Data (DPos, Size);
                  W : constant Natural := Type_Bytes (Typ);
                  V : Float_Vectors.Vector;
               begin
                  if Kind in K_Baseline_Min | K_Baseline_Max and then Typ in T_Float | T_Double then
                     for I in 0 .. D'Length / W - 1 loop
                        V.Append ((if Typ = T_Float then F32 (D, I * W) else F64 (D, I * W)));
                     end loop;
                     if Kind = K_Baseline_Min then
                        P.Ann_Onset := V;
                     else
                        P.Ann_End := V;
                     end if;
                  elsif Kind = K_Comment and then Typ = T_String then
                     P.Ann_Desc := Split_Names (Latin1 (D));
                  elsif Kind = K_Meas_Date and then W > 0 and then D'Length >= W then
                     P.Ann_Orig := True;
                     P.Ann_Orig_S := (case Typ is
                                         when T_Double => F64 (D, 0) +
                                           (if D'Length >= 16 then F64 (D, 8) / 1.0E6 else 0.0),
                                         when T_Float => F32 (D, 0),
                                         when others => Long_Float (I32 (D, 0)) +
                                           (if D'Length >= 8 then Long_Float (I32 (D, 4)) / 1.0E6 else 0.0));
                  end if;
               end;

            elsif Top in B_Raw | B_Continuous | B_Ias_Raw and then Top = P.Raw_Kind then
               case Kind is
                  when K_First_Sample =>
                     P.First_Samp := Int_Of (Data (DPos, Size));
                  when K_Data_Skip =>
                     if Got_Buf then
                        N_Skip := Int_Of (Data (DPos, Size));
                     else
                        First_Skip := Int_Of (Data (DPos, Size));
                     end if;
                  when K_Skip_Samp =>
                     declare
                        N : constant Long_Long_Integer := Int_Of (Data (DPos, Size));
                     begin
                        if N > 0 then
                           P.Segments.Append ((File => File, Pos => -1, Typ => 0,
                                               First => Sample, Count => N));
                           Sample := Sample + N;
                           P.Skip_Samp := P.Skip_Samp + N;
                        end if;
                     end;
                  when K_Data_Buffer =>
                     declare
                        W : constant Natural := Type_Bytes (Typ);
                        N : Long_Long_Integer;
                     begin
                        if W = 0 then
                           raise Meddb.Error with Path & ": cannot read FIF data buffers of " &
                             Type_Name (Typ) & " (complex or packed data)";
                        end if;
                        if P.Nchan <= 0 then
                           raise Meddb.Error with Path & ": data buffer before the channel count";
                        end if;
                        if Size mod Long_Long_Integer (W * P.Nchan) /= 0 then
                           raise Meddb.Error with Path & ": data buffer of" &
                             Long_Long_Integer'Image (Size) & " bytes does not hold whole samples of" &
                             Integer'Image (P.Nchan) & " channels";
                        end if;
                        N := Size / Long_Long_Integer (W * P.Nchan);
                        if not Got_Buf and then First_Skip > 0 then
                           --  an initial skip only moves the first sample (MNE)
                           P.First_Samp := P.First_Samp + N * First_Skip;
                        end if;
                        if N_Skip > 0 then
                           P.Segments.Append ((File => File, Pos => -1, Typ => 0,
                                               First => Sample, Count => N_Skip * N));
                           Sample := Sample + N_Skip * N;
                           N_Skip := 0;
                        end if;
                        P.Segments.Append ((File => File, Pos => DPos, Typ => Typ,
                                            First => Sample, Count => N));
                        Sample := Sample + N;
                        Got_Buf := True;
                        P.Buffers := P.Buffers + 1;
                        Note_Type (Typ);
                     end;
                  when others =>
                     null;
               end case;

            elsif Top = B_Ref then
               case Kind is
                  when K_Ref_Role => Ref_Role := Int_Of (Data (DPos, Size));
                  when K_Ref_File_Num => Ref_Num := Int_Of (Data (DPos, Size));
                  when K_Ref_Name =>
                     Ref_Name := To_Unbounded_String (Latin1 (Data (DPos, Size)));
                  when others => null;
               end case;
            end if;

            if Next = 0 then
               Pos := DPos + Size;
            elsif Next > 0 then
               Pos := Next;
            else
               exit;
            end if;
         end;
      end loop;
      P.Samples := Sample - Start;
   end Scan;

   --  Name of the next part of a split recording (mne/_fiff/open.py).
   function Next_Path (Path : String; P : Part) return String is
      Dir  : constant String := Ada.Directories.Containing_Directory (Path);
      Base : constant String := Ada.Directories.Simple_Name (Path);
   begin
      if P.Next_Name /= "" then
         return Ada.Directories.Compose (Dir, Ada.Directories.Simple_Name (To_String (P.Next_Name)));
      elsif P.Next_Num >= 0 then
         declare
            Dot  : constant Natural := Ada.Strings.Fixed.Index (Base, ".");
            Dash : Natural := Ada.Strings.Fixed.Index (Base, "-", Ada.Strings.Backward);
            Num  : constant String := Types.Trim (Long_Long_Integer'Image (P.Next_Num));
         begin
            if Dot = 0 then
               return "";
            end if;
            if Dash = 0 or else Dash > Dot
              or else (for some C of Base (Dash + 1 .. Dot - 1) => C not in '0' .. '9')
              or else Dash + 1 > Dot - 1
            then
               Dash := 0;
            end if;
            if Dash = 0 then
               return Ada.Directories.Compose
                 (Dir, Base (Base'First .. Dot - 1) & "-" & Num & Base (Dot .. Base'Last));
            end if;
            return Ada.Directories.Compose
              (Dir, Base (Base'First .. Dash - 1) & "-" & Num & Base (Dot .. Base'Last));
         end;
      end if;
      return "";
   end Next_Path;
   ---------------------------------------------------------------------------
   --  Channel types, display units

   type Display is record
      Kind_Name : Unbounded_String;
      Units     : Unbounded_String;
      Scale     : Long_Float := 1.0;
   end record;

   function Unit_Display (Unit : Integer; Scale : out Long_Float) return String is
   begin
      Scale := 1.0;
      case Unit is
         when 107 => Scale := 1.0E6; return "uV";
         when 112 => Scale := 1.0E15; return "fT";
         when 201 => Scale := 1.0E13; return "fT/cm";
         when -1 | 0 => return "";
         when 1 => return "m";
         when 3 => return "s";
         when 4 => return "A";
         when 7 => return "rad";
         when 101 => return "Hz";
         when 103 => return "Pa";
         when 109 => return "Ohm";
         when 114 => return "degC";
         when 202 => return "Am";
         when others => return "unit" & Integer'Image (Unit);
      end case;
   end Unit_Display;

   function Describe (C : Ch_Info) return Display is
      D : Display;
      S : Long_Float;
      K : constant String :=
        (case C.Kind is
            when 1 => (if C.Unit = 201 then "grad" elsif C.Unit = 112 then "mag" else "meg"),
            when 301 => "ref_meg",
            when 2 => "eeg",
            when 3 => "stim",
            when 102 => "bio",
            when 201 => "mcg",
            when 202 => "eog",
            when 302 => "emg",
            when 402 => "ecg",
            when 502 => "misc",
            when 602 => "resp",
            when 802 => "seeg",
            when 803 => "dbs",
            when 900 => "syst",
            when 902 => "ecog",
            when 910 => "ias",
            when 920 => "exci",
            when 1000 => "dipole",
            when 1001 => "gof",
            when 1100 => "fnirs",
            when 1200 => "temperature",
            when 1300 => "gsr",
            when 1400 => "eyegaze",
            when others => "kind" & Integer'Image (C.Kind));
   begin
      D.Kind_Name := To_Unbounded_String (K);
      if C.Kind = 3 then
         D.Units := Null_Unbounded_String;
         D.Scale := 1.0;
      else
         D.Units := To_Unbounded_String (Unit_Display (C.Unit, S));
         D.Scale := S;
      end if;
      return D;
   end Describe;

   function Iso_Utc (Seconds : Long_Float) return String is
      use Ada.Calendar;
      Epoch : constant Time := Formatting.Time_Of (1970, 1, 1, 0, 0, 0, 0.0, Time_Zone => 0);
      Whole : constant Long_Float := Long_Float'Floor (Seconds);
      Frac  : constant Long_Float := Seconds - Whole;
      T     : constant Time := Epoch + Duration (Whole);
      Y     : Year_Number;
      Mo    : Month_Number;
      D     : Day_Number;
      H     : Formatting.Hour_Number;
      Mi    : Formatting.Minute_Number;
      Se    : Formatting.Second_Number;
      Sub   : Formatting.Second_Duration;
      Usec  : constant Integer := Integer'Min (999_999, Integer (Long_Float'Rounding (Frac * 1.0E6)));
      function Two (N : Integer) return String is
        (if N < 10 then "0" & Types.Trim (Integer'Image (N)) else Types.Trim (Integer'Image (N)));
      U : constant String := Types.Trim (Integer'Image (Usec));
   begin
      Formatting.Split (T, Y, Mo, D, H, Mi, Se, Sub, Time_Zone => 0);
      return Types.Trim (Integer'Image (Y)) & "-" & Two (Mo) & "-" & Two (D) & "T" &
        Two (H) & ":" & Two (Mi) & ":" & Two (Se) & "." &
        (1 .. 6 - U'Length => '0') & U & "Z";
   end Iso_Utc;

   ---------------------------------------------------------------------------

   type Source_Access is access Source;
   type Source_Array is array (Positive range <>) of Source_Access;

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording)
   is
      Max_Parts : constant := 64;
      Sources   : Source_Array (1 .. Max_Parts);
      N_Parts   : Natural := 0;
      Main      : Part;
      Total     : Long_Long_Integer := 0;
      Fs        : Long_Float;
      Nch       : Natural;
      Chans     : Ch_Vectors.Vector;
      Disp      : array (1 .. 4096) of Display;
      Mult      : array (1 .. 4096) of Long_Float;
      Part_Names : Unbounded_String;
      Skipped   : Long_Long_Integer := 0;

      procedure Close_All is
      begin
         for I in 1 .. N_Parts loop
            Close (Sources (I).all);
         end loop;
      end Close_All;

      function Comment (S : String) return Unbounded_String renames To_Unbounded_String;
   begin
      Rec := (others => <>);
      N_Parts := 1;
      Sources (1) := new Source;
      Open (Sources (1).all, Path);
      Scan (Sources (1).all, Path, 1, Main, 0);
      Part_Names := To_Unbounded_String (Ada.Directories.Simple_Name (Path));

      if Main.Raw_Kind = 0 then
         raise Meddb.Error with Path & ": no raw data block" &
           (if Main.Other_Blocks /= "" then " (found:" & To_String (Main.Other_Blocks) &
              "); evoked and other processed FIF files are not supported"
            else "");
      end if;
      if Main.Nchan <= 0 or else not (Main.Sfreq > 0.0) then
         raise Meddb.Error with Path & ": measurement info lacks the channel count or sampling rate";
      end if;
      if Natural (Main.Chans.Length) /= Main.Nchan or else Main.Nchan > 4096 then
         raise Meddb.Error with Path & ":" & Integer'Image (Main.Nchan) &
           " channels declared but" & Natural'Image (Natural (Main.Chans.Length)) &
           " channel info records found";
      end if;
      Fs := Main.Sfreq;
      Nch := Main.Nchan;
      Total := Main.Samples;
      --  Split files: follow FIFFB_REF next-file blocks.
      declare
         Cur  : Unbounded_String := To_Unbounded_String (Path);
         Prev : Part := Main;
      begin
         while N_Parts < Max_Parts loop
            declare
               Next : constant String := Next_Path (To_String (Cur), Prev);
               P    : Part;
            begin
               exit when Next = "";
               if not Ada.Directories.Exists (Next) then
                  Rec.Comments.Append (Comment
                    ("next part of this split recording (" & Ada.Directories.Simple_Name (Next) &
                     ") not found; read the parts present"));
                  exit;
               end if;
               N_Parts := N_Parts + 1;
               Sources (N_Parts) := new Source;
               Open (Sources (N_Parts).all, Next);
               Scan (Sources (N_Parts).all, Next, N_Parts, P, Total);
               if P.Nchan /= Main.Nchan or else P.Sfreq /= Main.Sfreq then
                  raise Meddb.Error with Next & ": split part has a different channel count or rate";
               end if;
               if P.First_Samp /= Main.First_Samp + Total then
                  Rec.Comments.Append (Comment
                    (Ada.Directories.Simple_Name (Next) & " starts at sample" &
                     Long_Long_Integer'Image (P.First_Samp) & ", expected" &
                     Long_Long_Integer'Image (Main.First_Samp + Total) &
                     "; parts are joined end to end as MNE does"));
               end if;
               Main.Segments.Append (P.Segments);
               Total := Total + P.Samples;
               Main.Buffers := Main.Buffers + P.Buffers;
               if P.Truncated_At >= 0 and then Main.Truncated_At < 0 then
                  Main.Truncated_At := P.Truncated_At;
               end if;
               Append (Part_Names, ", " & Ada.Directories.Simple_Name (Next));
               Prev := P;
               Cur := To_Unbounded_String (Next);
            end;
         end loop;
      end;

      --  Channels: the extended FIFFB_CH_INFO blocks override the 96-byte
      --  records (long names and so on), as MNE does.
      Chans := Main.Chans;
      if not Main.Ext.Is_Empty then
         if Natural (Main.Ext.Length) /= Nch then
            Rec.Comments.Append (Comment ("extended channel info count differs from the channel count; ignored"));
         else
            for I in 1 .. Nch loop
               declare
                  C   : Ch_Info := Chans (I);
                  E   : constant Ch_Info := Main.Ext (I);
                  Set : constant Ch_Info := Main.Ext_Set (I);
               begin
                  if Set.Name /= "" then C.Name := E.Name; end if;
                  if Set.Kind = 1 then C.Kind := E.Kind; end if;
                  if Set.Rng = 1.0 then C.Rng := E.Rng; end if;
                  if Set.Cal = 1.0 then C.Cal := E.Cal; end if;
                  if Set.Coil = 1 then C.Coil := E.Coil; end if;
                  if Set.Unit = 1 then C.Unit := E.Unit; end if;
                  if Set.Unit_Mul = 1 then C.Unit_Mul := E.Unit_Mul; end if;
                  Chans.Replace_Element (I, C);
               end;
            end loop;
         end if;
      end if;

      declare
         Has_Eeg   : Boolean := False;
         Any_Shown : Boolean := False;
      begin
         for I in 1 .. Nch loop
            Disp (I) := Describe (Chans (I));
            --  calibration exactly as MNE: range * cal (float32 values), then
            --  the display scale
            Mult (I) := Chans (I).Rng * Chans (I).Cal * Disp (I).Scale;
            Has_Eeg := Has_Eeg or else Chans (I).Kind in 2 | 802 | 803 | 902;
         end loop;
         for I in 1 .. Nch loop
            declare
               K : constant String := To_String (Disp (I).Kind_Name);
            begin
               if not ((Has_Eeg and then (K = "grad" or else K = "mag" or else K = "meg"
                                          or else K = "ref_meg"))
                       or else K = "stim" or else K = "syst" or else K = "ias" or else K = "exci")
               then
                  Any_Shown := True;
               end if;
            end;
         end loop;

         Rec.Name := To_Unbounded_String (Ada.Directories.Simple_Name (Path));
         Rec.Format_Name := To_Unbounded_String ("fif");
         Rec.Source := To_Unbounded_String (Path);
         Rec.Duration := Long_Float (Total) / Fs;
         if Main.Has_Date then
            Rec.Start_Time := To_Unbounded_String
              (Iso_Utc (Long_Float (Main.Date_Sec) + Long_Float (Main.Date_Usec) / 1.0E6 +
                        Long_Float (Main.First_Samp) / Fs));
         end if;

         for I in 1 .. Nch loop
            declare
               C  : constant Ch_Info := Chans (I);
               Ch : Types.Channel;
               K  : constant String := To_String (Disp (I).Kind_Name);
            begin
               Ch.Label := C.Name;
               Ch.Units := Disp (I).Units;
               Ch.Sampling_Rate := Fs;
               Ch.Samples_In_File := Total;
               Ch.Gain := Mult (I);
               Ch.Kind := Disp (I).Kind_Name;
               Ch.Hidden := Any_Shown and then
                 ((Has_Eeg and then (K = "grad" or else K = "mag" or else K = "meg"
                                     or else K = "ref_meg"))
                  or else K = "stim" or else K = "syst" or else K = "ias" or else K = "exci");
               for B of Main.Bads loop
                  if B = C.Name then
                     Ch.Note := To_Unbounded_String ("bad channel (marked in the file)");
                  end if;
               end loop;
               Types.Add_Channel (Rec, Ch);
            end;
         end loop;
      end;

      --  Window
      declare
         Load  : Boolean;
         Span  : Long_Float;
         K0    : Long_Long_Integer := 0;
         Count : Long_Long_Integer := 0;
         Start : constant Long_Float := Long_Float'Max (0.0, Req.Start);
      begin
         Types.Decide_Load (Rec.Duration, Fs, Req, Load, Span);
         if Load then
            K0 := Types.Start_Index (Fs, Start);
            Count := Types.Sample_Count (Fs, Span, Total, Start);
         end if;
         Rec.Window_Start := Long_Float (K0) / Fs;
         Rec.Window_Duration := Long_Float (Count) / Fs;

         if Count > 0 then
            declare
               type Vec_Array is array (1 .. Nch) of Types.Sample_Vectors.Vector;
               Data : Vec_Array;
               Stop : constant Long_Long_Integer := K0 + Count;
            begin
               for V of Data loop
                  V.Reserve_Capacity (Ada.Containers.Count_Type (Count));
               end loop;
               for Seg of Main.Segments loop
                  if Seg.First + Seg.Count > K0 and then Seg.First < Stop then
                     declare
                        R0 : constant Long_Long_Integer := Long_Long_Integer'Max (K0, Seg.First) - Seg.First;
                        R1 : constant Long_Long_Integer := Long_Long_Integer'Min (Stop, Seg.First + Seg.Count) - Seg.First;
                     begin
                        if Seg.Pos < 0 then
                           for V of Data loop
                              for K in R0 .. R1 - 1 loop
                                 V.Append (NaN);
                              end loop;
                           end loop;
                        else
                           declare
                              W     : constant Natural := Type_Bytes (Seg.Typ);
                              Row   : constant Long_Long_Integer := Long_Long_Integer (W * Nch);
                              Chunk : constant Long_Long_Integer :=
                                Long_Long_Integer'Max (1, 4 * 1024 * 1024 / Row);
                              R     : Long_Long_Integer := R0;
                           begin
                              while R < R1 loop
                                 declare
                                    N   : constant Long_Long_Integer := Long_Long_Integer'Min (Chunk, R1 - R);
                                    Buf : Zlib.Bytes_Access :=
                                      new Stream_Element_Array (1 .. Stream_Element_Offset (N * Row));
                                 begin
                                    Read_Into (Sources (Seg.File).all, Seg.Pos + R * Row, Buf.all);
                                    for J in 0 .. N - 1 loop
                                       for C in 1 .. Nch loop
                                          Data (C).Append
                                            (Value_At (Buf.all, Natural (J * Row) + (C - 1) * W, Seg.Typ)
                                             * Mult (C));
                                       end loop;
                                    end loop;
                                    Zlib.Free (Buf);
                                    R := R + N;
                                 end;
                              end loop;
                           end;
                        end if;
                     end;
                  end if;
               end loop;
               for C in 1 .. Nch loop
                  Types.Set_Samples (Rec, C, Data (C));
               end loop;
            end;
         end if;
      end;
      --  Annotations: MNE annotations, skipped buffers, stim events.
      declare
         First_Time : constant Long_Float := Long_Float (Main.First_Samp) / Fs;
         W0 : constant Long_Float := Rec.Window_Start;
         W1 : constant Long_Float := Rec.Window_Start + Rec.Window_Duration;
         Loaded : constant Boolean := Types.Loaded_Count (Rec) > 0;
         All_Anns : Types.Annotation_Vectors.Vector;
         Events : Natural := 0;
         Stim_Names : Unbounded_String;
      begin
         if Main.Has_Annot then
            declare
               N : constant Natural := Natural (Main.Ann_Onset.Length);
               Shift : Long_Float;
            begin
               if Main.Ann_Orig then
                  --  onsets count from orig_time; ours from the first sample
                  Shift := (if Main.Has_Date
                            then Main.Ann_Orig_S - (Long_Float (Main.Date_Sec) +
                                                    Long_Float (Main.Date_Usec) / 1.0E6)
                            else 0.0) - First_Time;
               elsif Main.Has_Date then
                  Shift := 0.0;            --  already relative to the first sample
               else
                  Shift := -First_Time;
               end if;
               if Natural (Main.Ann_End.Length) /= N or else Natural (Main.Ann_Desc.Length) /= N then
                  Rec.Comments.Append (Comment ("MNE annotation block is inconsistent; ignored"));
               else
                  for I in 1 .. N loop
                     declare
                        A : Types.Annotation;
                     begin
                        A.Onset := Main.Ann_Onset (I) + Shift;
                        A.Duration := Long_Float'Max (0.0, Main.Ann_End (I) - Main.Ann_Onset (I));
                        A.Label := Main.Ann_Desc (I);
                        A.Description := To_Unbounded_String ("MNE annotation");
                        All_Anns.Append (A);
                     end;
                  end loop;
               end if;
            end;
         end if;

         for Seg of Main.Segments loop
            if Seg.Pos < 0 then
               Skipped := Skipped + Seg.Count;
               All_Anns.Append ((Onset => Long_Float (Seg.First) / Fs,
                                 Duration => Long_Float (Seg.Count) / Fs,
                                 Label => To_Unbounded_String ("BAD_ACQ_SKIP"),
                                 Channel => Null_Unbounded_String,
                                 Description => To_Unbounded_String
                                   ("skipped data buffer (no samples; NaN here, zeros in MNE)")));
            end if;
         end loop;

         --  stim channel(s), chosen as mne.find_events does by default
         declare
            Picks : Int_Vectors.Vector;
            Data_Bytes : Long_Long_Integer := 0;
            Scan_All : Boolean;
            S0, S1 : Long_Long_Integer;
         begin
            for I in 1 .. Nch loop
               if Chans (I).Name = "STI101" then
                  Picks.Append (I);
               end if;
            end loop;
            if Picks.Is_Empty then
               for I in 1 .. Nch loop
                  if Chans (I).Name = "STI 014" then
                     Picks.Append (I);
                  end if;
               end loop;
            end if;
            if Picks.Is_Empty then
               for I in 1 .. Nch loop
                  if Chans (I).Kind = 3 then
                     Picks.Append (I);
                  end if;
               end loop;
            end if;
            for Seg of Main.Segments loop
               if Seg.Pos >= 0 then
                  Data_Bytes := Data_Bytes + Seg.Count * Long_Long_Integer (Type_Bytes (Seg.Typ) * Nch);
               end if;
            end loop;
            Scan_All := Data_Bytes <= Event_Scan_Limit;
            S0 := (if Scan_All then 0 else Long_Long_Integer (W0 * Fs));
            S1 := (if Scan_All then Total else Long_Long_Integer (W1 * Fs));
            for Pick of Picks loop
               declare
                  Values : array (0 .. Natural (S1 - S0)) of Long_Long_Integer := (others => 0);
                  N : constant Long_Long_Integer := S1 - S0;
                  type Step is record
                     At_Sample : Long_Long_Integer;
                     Pre, Post : Long_Long_Integer;
                  end record;
                  package Step_Vectors is new Ada.Containers.Vectors (Positive, Step);
                  Steps : Step_Vectors.Vector;
                  Onsets, Offsets : Int_Vectors.Vector;
               begin
                  if Stim_Names /= "" then
                     Append (Stim_Names, ", ");
                  end if;
                  Append (Stim_Names, Chans (Pick).Name);
                  for Seg of Main.Segments loop
                     if Seg.Pos >= 0 and then Seg.First + Seg.Count > S0 and then Seg.First < S1 then
                        declare
                           W   : constant Natural := Type_Bytes (Seg.Typ);
                           Row : constant Long_Long_Integer := Long_Long_Integer (W * Nch);
                           R0  : constant Long_Long_Integer := Long_Long_Integer'Max (S0, Seg.First) - Seg.First;
                           R1  : constant Long_Long_Integer := Long_Long_Integer'Min (S1, Seg.First + Seg.Count) - Seg.First;
                           Chunk : constant Long_Long_Integer := Long_Long_Integer'Max (1, 4 * 1024 * 1024 / Row);
                           R   : Long_Long_Integer := R0;
                        begin
                           while R < R1 loop
                              declare
                                 M   : constant Long_Long_Integer := Long_Long_Integer'Min (Chunk, R1 - R);
                                 Buf : Zlib.Bytes_Access :=
                                   new Stream_Element_Array (1 .. Stream_Element_Offset (M * Row));
                              begin
                                 Read_Into (Sources (Seg.File).all, Seg.Pos + R * Row, Buf.all);
                                 for J in 0 .. M - 1 loop
                                    declare
                                       --  in SI, as MNE; int64 cast truncates
                                       V : constant Long_Float := Value_At
                                         (Buf.all, Natural (J * Row) + (Pick - 1) * W, Seg.Typ)
                                         * (Chans (Pick).Rng * Chans (Pick).Cal);
                                    begin
                                       Values (Natural (Seg.First + R + J - S0)) :=
                                         (if abs V < 9.0E18 then abs Long_Long_Integer (Long_Float'Truncation (V))
                                          else 0);
                                    end;
                                 end loop;
                                 Zlib.Free (Buf);
                                 R := R + M;
                              end;
                           end loop;
                        end;
                     end if;
                  end loop;
                  --  steps, with a final step back to 0 (pad_stop=0)
                  for I in 1 .. Natural (N) - 1 loop
                     if Values (I) /= Values (I - 1) then
                        Steps.Append ((S0 + Long_Long_Integer (I), Values (I - 1), Values (I)));
                     end if;
                  end loop;
                  if N > 0 then
                     declare
                        Last_V : constant Long_Long_Integer :=
                          (if Steps.Is_Empty then Values (0) else Steps.Last_Element.Post);
                     begin
                        if Last_V /= 0 then
                           Steps.Append ((S1, Last_V, 0));
                        end if;
                     end;
                  end if;
                  --  consecutive="increasing"
                  for I in 1 .. Natural (Steps.Length) loop
                     declare
                        St : constant Step := Steps (I);
                     begin
                        if St.Post > St.Pre then
                           Onsets.Append (I);
                        end if;
                        if (St.Post > St.Pre or else St.Post = 0) and then St.Pre > 0 then
                           Offsets.Append (I);
                        end if;
                     end;
                  end loop;
                  if not Onsets.Is_Empty and then not Offsets.Is_Empty then
                     if Onsets.First_Element > Offsets.First_Element then
                        Offsets.Delete_First;
                     end if;
                     if not Offsets.Is_Empty and then Onsets.Last_Element > Offsets.Last_Element then
                        Onsets.Delete_Last;
                     end if;
                     if not Offsets.Is_Empty then
                        for I of Onsets loop
                           declare
                              St : constant Step := Steps (I);
                           begin
                              Events := Events + 1;
                              All_Anns.Append
                                ((Onset => Long_Float (St.At_Sample) / Fs,
                                  Duration => 0.0,
                                  Label => To_Unbounded_String (Types.Trim (Long_Long_Integer'Image (St.Post))),
                                  Channel => Chans (Pick).Name,
                                  Description => To_Unbounded_String
                                    ("stim event, sample" &
                                     Long_Long_Integer'Image (St.At_Sample + Main.First_Samp) &
                                     " (from" & Long_Long_Integer'Image (St.Pre) & ")")));
                           end;
                        end loop;
                     end if;
                  end if;
               end;
            end loop;
            if not Picks.Is_Empty then
               Rec.Comments.Append (Comment
                 (Types.Trim (Natural'Image (Events)) & " event(s) on " & To_String (Stim_Names) &
                  " (mne.find_events defaults; label = trigger value)" &
                  (if Scan_All then "" else "; file too large, only the loaded window was scanned")));
            end if;
         end;

         --  sort by onset (stable insertion: annotations are few)
         declare
            Sorted : Types.Annotation_Vectors.Vector;
         begin
            for A of All_Anns loop
               declare
                  Pos : Natural := Natural (Sorted.Length);
               begin
                  while Pos > 0 and then Sorted (Pos).Onset > A.Onset loop
                     Pos := Pos - 1;
                  end loop;
                  Sorted.Insert (Pos + 1, A);
               end;
            end loop;
            Rec.Annotations_In_File := Natural (Sorted.Length);
            for A of Sorted loop
               if not Loaded or else (A.Onset < W1
                                      and then (A.Onset >= W0 or else A.Onset + A.Duration > W0 + 1.0e-9)) then
                  Rec.Annotations.Append (A);
               end if;
            end loop;
         end;
      end;
      --  Comments and structure
      declare
         Counts : Unbounded_String;
         procedure Count_Kind (K : String) is
            N : Natural := 0;
         begin
            for I in 1 .. Nch loop
               if Disp (I).Kind_Name = K then
                  N := N + 1;
               end if;
            end loop;
            if N > 0 then
               Append (Counts, (if Counts = "" then "" else ", ") & Types.Trim (Natural'Image (N)) & " " & K);
            end if;
         end Count_Kind;
         Seen : Name_Vectors.Vector;
         Hidden_Kinds : Unbounded_String;
      begin
         for I in 1 .. Nch loop
            if not Seen.Contains (Disp (I).Kind_Name) then
               Seen.Append (Disp (I).Kind_Name);
               Count_Kind (To_String (Disp (I).Kind_Name));
               if Rec.Channels (I).Hidden then
                  Append (Hidden_Kinds, (if Hidden_Kinds = "" then "" else ", ") &
                          To_String (Disp (I).Kind_Name));
               end if;
            end if;
         end loop;
         Rec.Comments.Append (Comment
           ("FIF " & Block_Name (Main.Raw_Kind) & ":" & Integer'Image (Nch) & " channels (" &
            To_String (Counts) & ") at " & Types.Format_Number (Fs) & " Hz, " &
            Types.Trim (Natural'Image (Main.Buffers)) & " data buffers (" & To_String (Main.Types_Seen) & ")"));
         Rec.Comments.Append (Comment
           ("first_samp" & Long_Long_Integer'Image (Main.First_Samp) & " (" &
            Types.Format_Number (Long_Float (Main.First_Samp) / Fs) &
            " s after the measurement start); times here count from the first sample"));
         Rec.Comments.Append (Comment
           ("values in display units: V as uV, T as fT, T/m as fT/cm (raw * cal * range, then scaled)"));
         if Hidden_Kinds /= "" then
            Rec.Comments.Append (Comment
              ("hidden in the plot until toggled on: " & To_String (Hidden_Kinds)));
         end if;
         if N_Parts > 1 then
            Rec.Comments.Append (Comment
              ("split recording read from" & Natural'Image (N_Parts) & " files: " & To_String (Part_Names)));
         end if;
         if not Main.Bads.Is_Empty then
            declare
               L : Unbounded_String;
            begin
               for B of Main.Bads loop
                  Append (L, (if L = "" then "" else ", ") & B);
               end loop;
               Rec.Comments.Append (Comment ("bad channels: " & To_String (L)));
            end;
         end if;
         if Skipped > 0 then
            Rec.Comments.Append (Comment
              (Types.Trim (Long_Long_Integer'Image (Skipped)) &
               " samples are in skipped buffers: NaN here (MNE reads zeros), marked BAD_ACQ_SKIP"));
         end if;
         if Main.Skip_Samp > 0 then
            Rec.Comments.Append (Comment
              ("FIFF_DATA_SKIP_SAMP gaps were read as NaN (MNE does not interpret this tag)"));
         end if;
         if Main.Projs > 0 then
            Rec.Comments.Append (Comment
              (Types.Trim (Natural'Image (Main.Projs)) &
               " SSP projector(s) stored in the file, not applied (as mne.io.read_raw_fif)"));
         end if;
         if Main.Lowpass > 0.0 or else Main.Highpass >= 0.0 or else Main.Line_Freq > 0.0 then
            Rec.Comments.Append (Comment
              ("filter: highpass " & Types.Format_Number (Main.Highpass, 3) & " Hz, lowpass " &
               Types.Format_Number (Main.Lowpass, 3) & " Hz" &
               (if Main.Line_Freq > 0.0 then ", line " & Types.Format_Number (Main.Line_Freq, 1) & " Hz"
                else "")));
         end if;
         if Main.Description /= "" then
            Rec.Comments.Append (Comment ("description: " & To_String (Main.Description)));
         end if;
         if Main.Experimenter /= "" then
            Rec.Comments.Append (Comment ("experimenter: " & To_String (Main.Experimenter)));
         end if;
         for C of Chans loop
            if C.Unit_Mul /= 0 then
               Rec.Comments.Append (Comment
                 ("some channels carry a unit multiplier (unit_mul); like MNE, values are not rescaled by it"));
               exit;
            end if;
         end loop;
         if Main.Truncated_At >= 0 then
            Rec.Comments.Append (Comment
              ("file is truncated at byte" & Long_Long_Integer'Image (Main.Truncated_At) &
               "; read up to the last whole tag"));
         end if;

         declare
            Node : Types.Structure_Node;
         begin
            Node.Path := To_Unbounded_String (Block_Name (Main.Raw_Kind));
            Node.Dtype := Main.Types_Seen;
            Node.Rank := 2;
            Node.Dims (1) := Total;
            Node.Dims (2) := Long_Long_Integer (Nch);
            Node.N_Elements := Total * Long_Long_Integer (Nch);
            Rec.Structure.Append (Node);
            for I in 1 .. Nch loop
               Node := (others => <>);
               Node.Path := To_Unbounded_String
                 ("channel" & Integer'Image (I) & " " & To_String (Chans (I).Name));
               Node.Dtype := Disp (I).Kind_Name;
               Node.Rank := 1;
               Node.Dims (1) := Total;
               Node.N_Elements := Total;
               Rec.Structure.Append (Node);
            end loop;
         end;
      end;
      Close_All;
   exception
      when Constraint_Error | Storage_Error =>
         Close_All;
         raise Meddb.Error with Path & ": malformed FIF file";
      when others =>
         Close_All;
         raise;
   end Read;

end Meddb.Fif;
