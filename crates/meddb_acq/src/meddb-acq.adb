with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Interfaces;

with Meddb.Zlib;

package body Meddb.Acq is

   use Ada.Strings.Unbounded;
   use Ada.Streams;
   use Interfaces;

   --  File revisions (bioread file_revisions.py)
   V_35x  : constant := 36;
   V_370  : constant := 38;
   V_381  : constant := 41;
   V_400B : constant := 61;
   V_420  : constant := 108;
   V_42x  : constant := 121;
   V_430  : constant := 124;
   V_440  : constant := 128;

   type Bytes is array (Natural range <>) of Unsigned_8;
   type Bytes_Access is access Bytes;
   procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);

   function To_F64 is new Ada.Unchecked_Conversion (Unsigned_64, IEEE_Float_64);
   function To_I16 is new Ada.Unchecked_Conversion (Unsigned_16, Integer_16);
   function To_I32 is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);

   type Reader is record
      File : Stream_IO.File_Type;
      Size : Long_Long_Integer := 0;
      Big  : Boolean := False;
   end record;

   function Read_At (R : Reader; Offset : Long_Long_Integer; N : Natural) return Bytes is
      Buf  : Stream_Element_Array (1 .. Stream_Element_Offset (N));
      Last : Stream_Element_Offset := 0;
      Out_B : Bytes (0 .. N - 1);
   begin
      if Offset < 0 or else Offset + Long_Long_Integer (N) > R.Size then
         raise Meddb.Error with "AcqKnowledge: header at byte" &
           Long_Long_Integer'Image (Offset) & " runs past the end of the file";
      end if;
      if N = 0 then
         return Out_B;
      end if;
      Stream_IO.Set_Index (R.File, Stream_IO.Positive_Count (Offset + 1));
      Stream_IO.Read (R.File, Buf, Last);
      if Last /= Buf'Last then
         raise Meddb.Error with "AcqKnowledge: short read";
      end if;
      for K in Out_B'Range loop
         Out_B (K) := Unsigned_8 (Buf (Stream_Element_Offset (K + 1)));
      end loop;
      return Out_B;
   end Read_At;

   function U (B : Bytes; Off, N : Natural; Big : Boolean) return Unsigned_64 is
      V : Unsigned_64 := 0;
   begin
      for K in 0 .. N - 1 loop
         if Big then
            V := Shift_Left (V, 8) or Unsigned_64 (B (B'First + Off + K));
         else
            V := V or Shift_Left (Unsigned_64 (B (B'First + Off + K)), 8 * K);
         end if;
      end loop;
      return V;
   end U;

   function I16 (B : Bytes; Off : Natural; Big : Boolean) return Integer is
     (Integer (To_I16 (Unsigned_16 (U (B, Off, 2, Big)))));
   function I32 (B : Bytes; Off : Natural; Big : Boolean) return Long_Long_Integer is
     (Long_Long_Integer (To_I32 (Unsigned_32 (U (B, Off, 4, Big)))));
   function F64 (B : Bytes; Off : Natural; Big : Boolean) return Long_Float is
     (Long_Float (To_F64 (U (B, Off, 8, Big))));

   --  NUL-terminated text; Latin-1 (pre-4 files) is converted to UTF-8.
   function Text (B : Bytes; Off, N : Natural; Latin1 : Boolean) return String is
      R : Unbounded_String;
   begin
      for K in Off .. Off + N - 1 loop
         exit when K > B'Last - B'First;
         declare
            C : constant Unsigned_8 := B (B'First + K);
         begin
            exit when C = 0;
            if C < 32 then
               Append (R, ' ');
            elsif C < 128 or else not Latin1 then
               Append (R, Character'Val (C));
            else
               Append (R, Character'Val (16#C0# or Shift_Right (C, 6)));
               Append (R, Character'Val (16#80# or (C and 16#3F#)));
            end if;
         end;
      end loop;
      declare
         S    : constant String := To_String (R);
         Last : Natural := S'Last;
      begin
         while Last >= S'First and then S (Last) = ' ' loop
            Last := Last - 1;
         end loop;
         return S (S'First .. Last);
      end;
   end Text;

   type Chan is record
      Label, Units : Unbounded_String;
      Points       : Long_Long_Integer := 0;
      Scale        : Long_Float := 1.0;
      Offset       : Long_Float := 0.0;
      Order        : Integer := 0;
      Divider      : Long_Long_Integer := 1;
      Size         : Natural := 2;     --  bytes per sample
      Is_Float     : Boolean := False;
      Comp_Offset  : Long_Long_Integer := 0;
      Comp_Len     : Long_Long_Integer := 0;
      Uncomp_Len   : Long_Long_Integer := 0;
      --  window
      Load         : Boolean := False;
      Span         : Long_Float := 0.0;
      First        : Long_Long_Integer := 0;
      Count        : Long_Long_Integer := 0;
   end record;
   package Chan_Vectors is new Ada.Containers.Vectors (Positive, Chan);

   type Marker is record
      Sample  : Long_Long_Integer := 0;
      Channel : Integer := -1;
      Style   : Unbounded_String;
      Label   : Unbounded_String;
   end record;
   package Marker_Vectors is new Ada.Containers.Vectors (Positive, Marker);

   function Gcd (A, B : Long_Long_Integer) return Long_Long_Integer is
      X : Long_Long_Integer := A;
      Y : Long_Long_Integer := B;
      T : Long_Long_Integer;
   begin
      while Y /= 0 loop
         T := X mod Y;
         X := Y;
         Y := T;
      end loop;
      return X;
   end Gcd;

   function Version_Name (Rev : Integer) return String is
   begin
      case Rev is
         when 30 .. 33 => return "2.x";
         when 34 .. 37 => return "3.0-3.6";
         when 38 .. 40 => return "3.7";
         when 41 .. 44 => return "3.8";
         when 45 .. 60 => return "3.9";
         when 61 .. 83 => return "4.0";
         when 84 .. 107 => return "4.1";
         when 108 .. 123 => return "4.2";
         when 124 .. 127 => return "4.3";
         when 128 .. 131 => return "4.4";
         when 132 .. 140 => return "5.0";
         when others => return "unknown";
      end case;
   end Version_Name;

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording)
   is
      R        : Reader;
      Rev      : Integer;
      Latin1   : Boolean;
      Nch      : Natural;
      Base_Fs  : Long_Float;
      Compressed : Boolean := False;
      Chans    : Chan_Vectors.Vector;
      Markers  : Marker_Vectors.Vector;
      Pos      : Long_Long_Integer;
      Data_Start : Long_Long_Integer := -1;
      Data_Len : Long_Long_Integer := 0;
      Total_Slots : Long_Long_Integer := 0;
   begin
      Rec := (others => <>);
      begin
         Stream_IO.Open (R.File, Stream_IO.In_File, Path);
      exception
         when Stream_IO.Name_Error | Stream_IO.Use_Error =>
            raise Meddb.Error with "cannot open " & Path;
      end;
      R.Size := Long_Long_Integer (Stream_IO.Size (R.File));
      if R.Size < 64 then
         raise Meddb.Error with Path & " is too short for an AcqKnowledge file";
      end if;

      --  Graph header: byte order is the one giving the smaller revision.
      declare
         G   : constant Bytes := Read_At (R, 0, Natural (Long_Long_Integer'Min (R.Size, 2400)));
         Le  : constant Unsigned_64 := U (G, 2, 4, False);
         Be  : constant Unsigned_64 := U (G, 2, 4, True);
      begin
         R.Big := Be < Le;
         Rev := Integer (Unsigned_64'Min (Le, Be));
         if Rev < 30 or else Rev > 400 then
            raise Meddb.Error with Path & " is not an AcqKnowledge file (revision" &
              Integer'Image (Rev) & ")";
         end if;
         Latin1 := Rev < V_400B;
         Pos := I32 (G, 6, R.Big);
         Nch := Natural (I16 (G, 10, R.Big));
         Base_Fs := 1000.0 / F64 (G, 16, R.Big);
         if Rev >= V_400B and then G'Length >= 976 then
            Compressed := I32 (G, 972, R.Big) /= 0;
         elsif Rev >= V_381 and then G'Length >= 1940 then
            Compressed := I32 (G, 1936, R.Big) /= 0;
         end if;
         if Nch = 0 or else Nch > 4096 or else not (Base_Fs > 0.0) or else Base_Fs > 1.0e9 then
            raise Meddb.Error with "AcqKnowledge: implausible graph header (" &
              Natural'Image (Nch) & " channels)";
         end if;
         --  Padding headers (4.3+), each giving its own length.
         if Rev >= V_430 and then G'Length >= 2400 then
            for P in 1 .. I16 (G, 2398, R.Big) loop
               Pos := Pos + I32 (Read_At (R, Pos, 4), 0, R.Big);
            end loop;
         end if;
      end;

      --  Channel headers
      declare
         First_Len : Long_Long_Integer := 0;
         Start     : constant Long_Long_Integer := Pos;
      begin
         for I in 1 .. Nch loop
            declare
               Need : constant Natural := (if Rev >= V_400B then 154 else 252);
               H    : constant Bytes := Read_At (R, Pos, Need);
               C    : Chan;
               Len  : constant Long_Long_Integer := I32 (H, 0, R.Big);
            begin
               C.Label := To_Unbounded_String (Text (H, 6, 40, Latin1));
               C.Units := To_Unbounded_String (Text (H, 68, 20, Latin1));
               C.Points := I32 (H, 88, R.Big);
               C.Scale := F64 (H, 92, R.Big);
               C.Offset := F64 (H, 100, R.Big);
               C.Order := I16 (H, 108, R.Big);
               if Rev >= V_400B then
                  C.Divider := Long_Long_Integer (I16 (H, 152, R.Big));
               elsif Rev >= V_370 then
                  C.Divider := Long_Long_Integer (I16 (H, 250, R.Big));
               end if;
               if C.Divider <= 0 then
                  C.Divider := 1;
               end if;
               if Len <= 0 or else C.Points < 0 then
                  raise Meddb.Error with "AcqKnowledge: bad channel header" & Natural'Image (I);
               end if;
               if I = 1 then
                  First_Len := Len;
               end if;
               Chans.Append (C);
               Pos := Pos + Len;
            end;
         end loop;
         Pos := Start + Long_Long_Integer (Nch) * First_Len;
      end;
      --  Foreign data header, then a scan for the channel data-type headers.
      if Rev >= V_400B then
         Pos := Pos + I32 (Read_At (R, Pos, 4), 0, R.Big);
      else
         Pos := Pos + Long_Long_Integer (I16 (Read_At (R, Pos, 2), 0, R.Big));
      end if;
      for K in 0 .. 4095 loop
         exit when Pos + Long_Long_Integer (K + 4 * Nch) > R.Size;
         declare
            D  : constant Bytes := Read_At (R, Pos + Long_Long_Integer (K), 4 * Nch);
            Ok : Boolean := True;
         begin
            for I in 0 .. Nch - 1 loop
               declare
                  Size : constant Integer := I16 (D, 4 * I, R.Big);
                  Kind : constant Integer := I16 (D, 4 * I + 2, R.Big);
               begin
                  Ok := Ok and then ((Kind in 0 | 1 and then Size = 8) or else (Kind = 2 and then Size = 2));
               end;
            end loop;
            if Ok then
               for I in 0 .. Nch - 1 loop
                  Chans (I + 1).Size := I16 (D, 4 * I, R.Big);
                  Chans (I + 1).Is_Float := I16 (D, 4 * I + 2, R.Big) /= 2;
                  if Chans (I + 1).Is_Float then
                     Chans (I + 1).Scale := 1.0;
                     Chans (I + 1).Offset := 0.0;
                  end if;
               end loop;
               Data_Start := Pos + Long_Long_Integer (K + 4 * Nch);
               exit;
            end if;
         end;
      end loop;
      if Data_Start < 0 then
         raise Meddb.Error with "AcqKnowledge: cannot find the channel data-type headers";
      end if;
      for C of Chans loop
         Total_Slots := Long_Long_Integer'Max (Total_Slots, C.Points * C.Divider);
         if not Compressed then
            Data_Len := Data_Len + C.Points * Long_Long_Integer (C.Size);
         end if;
      end loop;
      if Data_Start + Data_Len > R.Size then
         raise Meddb.Error with "AcqKnowledge: file is shorter than its sample data (" &
           Long_Long_Integer'Image (Data_Start + Data_Len) & " bytes needed)";
      end if;

      --  Event markers
      Pos := Data_Start + Data_Len;
      begin
         if Rev >= V_400B then
            declare
               H_Len : constant Long_Long_Integer :=
                 25 + (if Rev >= V_42x then 8 else 0) + (if Rev >= V_440 then 8 else 0);
               Text_Off : constant Natural :=
                 14 + (if Rev >= V_42x then 8 else 0) + (if Rev >= V_440 then 8 else 0);
               H : constant Bytes := Read_At (R, Pos, Natural (H_Len));
               N : constant Long_Long_Integer := I32 (H, 4, R.Big) - 1;
            begin
               Pos := Pos + H_Len;
               for I in 1 .. N loop
                  declare
                     M  : Marker;
                     It : constant Bytes := Read_At (R, Pos, Text_Off + 2);
                     Tl : constant Integer := I16 (It, Text_Off, R.Big);
                  begin
                     M.Sample := I32 (It, 0, R.Big);
                     M.Channel := I16 (It, 8, R.Big);
                     M.Style := To_Unbounded_String (Text (It, 10, 4, False));
                     M.Label := To_Unbounded_String
                       (Text (Read_At (R, Pos + Long_Long_Integer (Text_Off + 2), Natural'Max (Tl, 0)),
                              0, Natural'Max (Tl, 0), Latin1));
                     Markers.Append (M);
                     Pos := Pos + Long_Long_Integer (Text_Off + 2 + Natural'Max (Tl, 0));
                  end;
               end loop;
            end;
         else
            declare
               H     : constant Bytes := Read_At (R, Pos, 8);
               N     : constant Long_Long_Integer := I32 (H, 4, R.Big);
               S_Len : constant Natural := (if Rev >= V_35x then 12 else 10);
            begin
               Pos := Pos + 8;
               for I in 1 .. N loop
                  declare
                     M  : Marker;
                     It : constant Bytes := Read_At (R, Pos, S_Len);
                     Tl : constant Integer :=
                       I16 (It, S_Len - 2, R.Big) + (if Rev >= V_35x then 1 else 0);
                  begin
                     M.Sample := I32 (It, 0, R.Big);
                     M.Label := To_Unbounded_String
                       (Text (Read_At (R, Pos + Long_Long_Integer (S_Len), Natural'Max (Tl, 0)),
                              0, Natural'Max (Tl, 0), Latin1));
                     Markers.Append (M);
                     Pos := Pos + Long_Long_Integer (S_Len + Natural'Max (Tl, 0));
                  end;
               end loop;
               if Rev >= V_381 and then Pos + 4 <= R.Size then
                  declare
                     Tag : constant Bytes := Read_At (R, Pos, 4);
                  begin
                     if Tag /= (16#44#, 16#33#, 16#22#, 16#11#) then
                        Pos := Pos + 84 + 28 * N;
                     end if;
                  end;
               end if;
            end;
         end if;
      exception
         when Meddb.Error =>
            if Compressed then
               raise;
            end if;
            Rec.Comments.Append (To_Unbounded_String
              ("event markers could not be read; samples are unaffected"));
      end;

      --  Compressed files: journal, then the compression headers.
      if Compressed then
         if Rev >= V_400B then
            Pos := Pos + I32 (Read_At (R, Pos, 4), 0, R.Big);
         elsif Rev >= V_370 then
            declare
               J : constant Bytes := Read_At (R, Pos, 10);
            begin
               if J (0 .. 3) /= (16#44#, 16#33#, 16#22#, 16#11#) then
                  raise Meddb.Error with "AcqKnowledge: journal header not found";
               end if;
               Pos := Pos + 10 + I32 (J, 6, R.Big);
            end;
         end if;
         if Rev >= V_400B then
            declare
               L : constant Natural := 52 + (if Rev >= V_420 then 6 else 0);
               H : constant Bytes := Read_At (R, Pos, L);
            begin
               Pos := Pos + Long_Long_Integer (L) + I32 (H, 24, R.Big) + I32 (H, 28, R.Big);
            end;
         else
            Pos := Pos + 38 + I32 (Read_At (R, Pos, 38), 34, R.Big);
         end if;
         for I in 1 .. Nch loop
            declare
               H : constant Bytes := Read_At (R, Pos, 60);
               C : Chan := Chans (I);
            begin
               C.Uncomp_Len := I32 (H, 52, R.Big);
               C.Comp_Len := I32 (H, 56, R.Big);
               C.Comp_Offset := Pos + 60 + I32 (H, 44, R.Big) + I32 (H, 48, R.Big);
               --  zlib cannot expand more than about 1032:1
               if C.Comp_Offset + C.Comp_Len > R.Size or else C.Comp_Len <= 0
                 or else C.Uncomp_Len < 0 or else C.Uncomp_Len > 1032 * C.Comp_Len + 64
               then
                  raise Meddb.Error with "AcqKnowledge: bad compression header for channel" &
                    Natural'Image (I);
               end if;
               Chans.Replace_Element (I, C);
               Pos := C.Comp_Offset + C.Comp_Len;
            end;
         end loop;
      end if;

      --  Recording metadata
      Rec.Name := To_Unbounded_String (Ada.Directories.Simple_Name (Path));
      Rec.Format_Name := To_Unbounded_String ("acqknowledge");
      Rec.Source := To_Unbounded_String (Path);
      Rec.Duration := Long_Float (Total_Slots) / Base_Fs;
      Rec.Comments.Append (To_Unbounded_String
        ("AcqKnowledge file revision" & Integer'Image (Rev) & " (~" & Version_Name (Rev) &
         "), " & (if R.Big then "big" else "little") & "-endian, " &
         (if Compressed then "zlib-compressed" else "uncompressed") &
         ", base rate " & Types.Format_Number (Base_Fs) & " Hz"));

      --  Window: start on a slot every loaded channel samples, so all
      --  channels begin exactly at Window_Start.
      declare
         Start : constant Long_Float := Long_Float'Max (0.0, Req.Start);
         L     : Long_Long_Integer := 1;
         Span  : Long_Float := 0.0;
         S0    : Long_Long_Integer;
         Any   : Boolean := False;
      begin
         for I in Chans.First_Index .. Chans.Last_Index loop
            declare
               C : Chan := Chans (I);
            begin
               Types.Decide_Load
                 (Rec.Duration, Base_Fs / Long_Float (C.Divider), Req, C.Load, C.Span);
               if C.Load and then C.Points > 0 then
                  Any := True;
                  Span := Long_Float'Max (Span, C.Span);
                  --  keep the alignment step under one second; beyond that a
                  --  slow channel just starts at its first sample after S0
                  if Long_Float (L * C.Divider / Gcd (L, C.Divider)) <= Base_Fs then
                     L := L * C.Divider / Gcd (L, C.Divider);
                  end if;
               else
                  C.Load := False;
               end if;
               Chans.Replace_Element (I, C);
            end;
         end loop;
         S0 := Long_Long_Integer (Long_Float'Floor (Start * Base_Fs / Long_Float (L))) * L;
         Rec.Window_Start := Long_Float (S0) / Base_Fs;
         if Any then
            for I in Chans.First_Index .. Chans.Last_Index loop
               declare
                  C  : Chan := Chans (I);
                  Fs : constant Long_Float := Base_Fs / Long_Float (C.Divider);
               begin
                  if C.Load then
                     C.First := (S0 + C.Divider - 1) / C.Divider;
                     --  cover the requested span from the requested start,
                     --  even though S0 may be a little earlier
                     C.Count := Long_Long_Integer'Min
                       (Long_Long_Integer'Max (0, C.Points - C.First),
                        Long_Long_Integer'Max
                          (1, Long_Long_Integer (Long_Float'Ceiling ((Start + C.Span) * Fs - 1.0E-6))
                              - C.First));
                     Rec.Window_Duration := Long_Float'Max
                       (Rec.Window_Duration,
                        Long_Float (C.First + C.Count) / Fs - Rec.Window_Start);
                     Chans.Replace_Element (I, C);
                  end if;
               end;
            end loop;
         end if;
         pragma Unreferenced (Span);
      end;
      --  Samples
      declare
         Data : Types.Sample_List.Vector;

         function Value (C : Chan; B : Bytes; Off : Natural; Big : Boolean) return Long_Float is
         begin
            if C.Is_Float then
               return F64 (B, Off, Big);
            end if;
            return Long_Float (I16 (B, Off, Big)) * C.Scale + C.Offset;
         end Value;
      begin
         for C of Chans loop
            Data.Append (Types.Sample_Vectors.Empty_Vector);
         end loop;
         if Compressed then
            for I in Chans.First_Index .. Chans.Last_Index loop
               declare
                  C : constant Chan := Chans (I);
               begin
                  if C.Load and then C.Count > 0 then
                     declare
                        --  on the heap: a compressed channel can be tens of MB
                        Src   : Meddb.Zlib.Bytes_Access :=
                          new Stream_Element_Array (1 .. Stream_Element_Offset (C.Comp_Len));
                        Last  : Stream_Element_Offset;
                        Out_B : Meddb.Zlib.Bytes_Access;
                     begin
                        Stream_IO.Set_Index (R.File, Stream_IO.Positive_Count (C.Comp_Offset + 1));
                        Stream_IO.Read (R.File, Src.all, Last);
                        if Last /= Src'Last then
                           Meddb.Zlib.Free (Src);
                           raise Meddb.Error with "AcqKnowledge: short read in compressed channel";
                        end if;
                        begin
                           Out_B := Meddb.Zlib.Uncompress (Src.all, Stream_Element_Offset (C.Uncomp_Len));
                        exception
                           when others =>
                              Meddb.Zlib.Free (Src);
                              raise;
                        end;
                        Meddb.Zlib.Free (Src);
                        declare
                           Avail : constant Long_Long_Integer :=
                             Long_Long_Integer (Out_B'Length) / Long_Long_Integer (C.Size);
                           B : Bytes (0 .. C.Size - 1);
                        begin
                           for K in C.First .. Long_Long_Integer'Min (C.First + C.Count, Avail) - 1 loop
                              for J in 0 .. C.Size - 1 loop
                                 B (J) := Unsigned_8
                                   (Out_B (Out_B'First + Stream_Element_Offset (K * Long_Long_Integer (C.Size)) +
                                           Stream_Element_Offset (J)));
                              end loop;
                              --  compressed data is always little-endian
                              Data (I).Append (Value (C, B, 0, False));
                           end loop;
                        end;
                        Meddb.Zlib.Free (Out_B);
                     end;
                  end if;
               end;
            end loop;
         else
            declare
               S0    : constant Long_Long_Integer :=
                 Long_Long_Integer (Long_Float'Rounding (Rec.Window_Start * Base_Fs));
               Off   : Long_Long_Integer := Data_Start;
               Need  : Natural := 0;
               Block : constant := 1_048_576;
               Buf   : Bytes_Access := new Bytes (0 .. Block - 1);
               B_Pos : Long_Long_Integer := 0;   --  file offset of Buf (0)
               B_Len : Natural := 0;
               Slot  : Long_Long_Integer := S0;

               procedure Take (N : Natural; Into : out Bytes) is
               begin
                  if Off + Long_Long_Integer (N) > B_Pos + Long_Long_Integer (B_Len) then
                     B_Pos := Off;
                     B_Len := Natural (Long_Long_Integer'Min
                       (Long_Long_Integer (Block), Data_Start + Data_Len - Off));
                     Buf (0 .. B_Len - 1) := Read_At (R, Off, B_Len);
                  end if;
                  Into := Buf (Natural (Off - B_Pos) .. Natural (Off - B_Pos) + N - 1);
                  Off := Off + Long_Long_Integer (N);
               end Take;
            begin
               for C of Chans loop
                  Off := Off + Long_Long_Integer'Min
                    ((S0 + C.Divider - 1) / C.Divider, C.Points) * Long_Long_Integer (C.Size);
                  if C.Load and then C.Count > 0 then
                     Need := Need + 1;
                  end if;
               end loop;
               while Need > 0 and then Slot < Total_Slots loop
                  for I in Chans.First_Index .. Chans.Last_Index loop
                     declare
                        C : Chan renames Chans.Constant_Reference (I);
                     begin
                        if Slot mod C.Divider = 0 and then Slot / C.Divider < C.Points then
                           declare
                              B : Bytes (0 .. C.Size - 1);
                              K : constant Long_Long_Integer := Slot / C.Divider;
                           begin
                              Take (C.Size, B);
                              if C.Load and then K >= C.First and then K < C.First + C.Count then
                                 Data (I).Append (Value (C, B, 0, R.Big));
                                 if K = C.First + C.Count - 1 then
                                    Need := Need - 1;
                                 end if;
                              end if;
                           end;
                        end if;
                     end;
                  end loop;
                  Slot := Slot + 1;
               end loop;
               Free (Buf);
            end;
         end if;

         for I in Chans.First_Index .. Chans.Last_Index loop
            declare
               C  : constant Chan := Chans (I);
               Ch : Types.Channel;
               Node : Types.Structure_Node;
            begin
               Ch.Label := C.Label;
               Ch.Units := C.Units;
               Ch.Sampling_Rate := Base_Fs / Long_Float (C.Divider);
               Ch.Samples_In_File := C.Points;
               if not C.Is_Float then
                  Ch.Gain := C.Scale;
               end if;
               if not C.Load then
                  Ch.Note := To_Unbounded_String ("not loaded; pass --duration or --full");
               end if;
               Types.Add_Channel (Rec, Ch);
               Types.Set_Samples (Rec, I, Data (I));
               if C.Is_Float then
                  declare
                     Wild : Natural := 0;
                  begin
                     for V of Data (I) loop
                        if not (abs V <= 1.0E30) then
                           Wild := Wild + 1;
                        end if;
                     end loop;
                     if Wild > 0 then
                        Rec.Comments.Append (To_Unbounded_String
                          (To_String (C.Label) & ":" & Natural'Image (Wild) &
                           " loaded float sample(s) are beyond 1e30 or not finite (stored that way in the file)"));
                     end if;
                  end;
               end if;
               Node.Path := To_Unbounded_String ("channel" & Natural'Image (I) & " " & To_String (C.Label));
               Node.Dtype := To_Unbounded_String (if C.Is_Float then "float64" else "int16");
               Node.Rank := 1;
               Node.Dims (1) := C.Points;
               Node.N_Elements := C.Points;
               Rec.Structure.Append (Node);
            end;
         end loop;
      end;

      --  Markers -> annotations (sample index is in base-rate samples).
      declare
         W0 : constant Long_Float := Rec.Window_Start;
         W1 : constant Long_Float := W0 + Rec.Window_Duration;
         Loaded : constant Boolean := Types.Loaded_Count (Rec) > 0;
         Outside : Natural := 0;
      begin
         Rec.Annotations_In_File := Natural (Markers.Length);
         for M of Markers loop
            declare
               A : Types.Annotation;
            begin
               A.Onset := Long_Float (M.Sample) / Base_Fs;
               A.Label := (if M.Label /= "" then M.Label else M.Style);
               A.Description := To_Unbounded_String
                 ((if M.Style /= "" then "type " & To_String (M.Style) else "event marker") &
                  ", sample" & Long_Long_Integer'Image (M.Sample));
               if M.Channel >= 0 then
                  for C of Chans loop
                     if C.Order = M.Channel then
                        A.Channel := C.Label;
                     end if;
                  end loop;
               end if;
               if A.Onset < 0.0 or else A.Onset > Rec.Duration then
                  Outside := Outside + 1;
               elsif not Loaded or else (A.Onset >= W0 and then A.Onset <= W1) then
                  Rec.Annotations.Append (A);
               end if;
            end;
         end loop;
         if Outside > 0 then
            Rec.Comments.Append (To_Unbounded_String
              (Types.Trim (Natural'Image (Outside)) &
               " event marker(s) have sample indices outside the recording and are not shown"));
         end if;
      end;
      Stream_IO.Close (R.File);
   exception
      when Constraint_Error | Storage_Error =>
         --  an implausible size or count in a damaged header
         if Stream_IO.Is_Open (R.File) then
            Stream_IO.Close (R.File);
         end if;
         raise Meddb.Error with Path & ": malformed AcqKnowledge header";
      when others =>
         if Stream_IO.Is_Open (R.File) then
            Stream_IO.Close (R.File);
         end if;
         raise;
   end Read;

end Meddb.Acq;
