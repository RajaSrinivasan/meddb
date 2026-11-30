with Ada.Directories;
with Ada.Finalization;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Conversion;
with Interfaces;
with Interfaces.C;
with Interfaces.C.Strings;
with System;

package body Meddb.Eeglab is

   use Ada.Strings.Unbounded;
   use Interfaces.C;
   use Interfaces.C.Strings;

   type Set_Ptr is new System.Address;
   Null_Set : constant Set_Ptr := Set_Ptr (System.Null_Address);

   function C_Open (Path : chars_ptr; Out_Set : access Set_Ptr) return int
   with Import, Convention => C, External_Name => "meddb_eeglab_open";
   procedure C_Close (Set : Set_Ptr)
   with Import, Convention => C, External_Name => "meddb_eeglab_close";
   function C_Error return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_last_error";
   function C_Setname (Set : Set_Ptr) return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_setname";
   function C_Nbchan (Set : Set_Ptr) return int
   with Import, Convention => C, External_Name => "meddb_eeglab_nbchan";
   function C_Pnts (Set : Set_Ptr) return long_long
   with Import, Convention => C, External_Name => "meddb_eeglab_pnts";
   function C_Trials (Set : Set_Ptr) return int
   with Import, Convention => C, External_Name => "meddb_eeglab_trials";
   function C_Srate (Set : Set_Ptr) return double
   with Import, Convention => C, External_Name => "meddb_eeglab_srate";
   function C_Xmin (Set : Set_Ptr) return double
   with Import, Convention => C, External_Name => "meddb_eeglab_xmin";
   function C_Ref (Set : Set_Ptr) return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_ref";
   function C_Data_File (Set : Set_Ptr) return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_data_file";
   function C_Inline (Set : Set_Ptr) return int
   with Import, Convention => C, External_Name => "meddb_eeglab_inline";
   function C_Label (Set : Set_Ptr; Index : int) return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_label";
   function C_Chantype (Set : Set_Ptr; Index : int) return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_chantype";
   function C_Nevents (Set : Set_Ptr) return int
   with Import, Convention => C, External_Name => "meddb_eeglab_nevents";
   function C_Event_Type (Set : Set_Ptr; Index : int) return chars_ptr
   with Import, Convention => C, External_Name => "meddb_eeglab_event_type";
   function C_Event_Latency (Set : Set_Ptr; Index : int) return double
   with Import, Convention => C, External_Name => "meddb_eeglab_event_latency";
   function C_Event_Duration (Set : Set_Ptr; Index : int) return double
   with Import, Convention => C, External_Name => "meddb_eeglab_event_duration";

   type Double_Array is array (Natural range <>) of aliased double
   with Convention => C;

   function C_Read_Inline
     (Set : Set_Ptr; Ch : int; Start : long_long; Count : int;
      Buf : System.Address) return int
   with Import, Convention => C, External_Name => "meddb_eeglab_read_inline";

   function Earlier (L, R : Types.Annotation) return Boolean is (L.Onset < R.Onset);
   package By_Onset is new Types.Annotation_Vectors.Generic_Sorting (Earlier);

   type Holder is new Ada.Finalization.Limited_Controlled with record
      Set : Set_Ptr := Null_Set;
   end record;

   overriding procedure Finalize (Item : in out Holder);

   overriding procedure Finalize (Item : in out Holder) is
   begin
      if Item.Set /= Null_Set then
         C_Close (Item.Set);
         Item.Set := Null_Set;
      end if;
   end Finalize;

   function S (P : chars_ptr) return String is
     (if P = Null_Ptr then "" else Value (P));

   function Is_Hdf5 (Path : String) return Boolean is
      use Ada.Streams;
      use type Stream_IO.Count;
      F   : Stream_IO.File_Type;
      Buf : Stream_Element_Array (1 .. 8);
      Got : Stream_Element_Offset;
      Sig : constant Stream_Element_Array :=
        (16#89#, 16#48#, 16#44#, 16#46#, 16#0D#, 16#0A#, 16#1A#, 16#0A#);
   begin
      --  MATLAB v7.3 files are HDF5 with a 512-byte user block.
      Stream_IO.Open (F, Stream_IO.In_File, Path);
      for Offset in 0 .. 1 loop
         if Stream_IO.Size (F) >= Stream_IO.Count (Offset * 512 + 8) then
            Stream_IO.Set_Index (F, Stream_IO.Positive_Count (Offset * 512 + 1));
            Stream_IO.Read (F, Buf, Got);
            if Got = 8 and then Buf = Sig then
               Stream_IO.Close (F);
               return True;
            end if;
         end if;
      end loop;
      Stream_IO.Close (F);
      return False;
   end Is_Hdf5;

   --  Read Count time points starting at point First from a float32 .fdt
   --  (channels x points, little-endian) into one vector per channel.
   procedure Read_Fdt
     (Path   : String;
      Nbchan : Positive;
      First  : Long_Long_Integer;
      Count  : Natural;
      Out_Ch : in out Types.Sample_List.Vector)
   is
      use Ada.Streams;
      use type Interfaces.Unsigned_32;
      subtype Word is Interfaces.Unsigned_32;
      function To_F32 is new Ada.Unchecked_Conversion (Word, Interfaces.IEEE_Float_32);
      F      : Stream_IO.File_Type;
      Row    : constant Stream_Element_Offset := Stream_Element_Offset (Nbchan) * 4;
      Chunk  : constant Natural := 4096;
      Buf    : Stream_Element_Array (1 .. Row * Stream_Element_Offset (Chunk));
      Done   : Natural := 0;
   begin
      Stream_IO.Open (F, Stream_IO.In_File, Path);
      Stream_IO.Set_Index
        (F, Stream_IO.Positive_Count (First * Long_Long_Integer (Row) + 1));
      while Done < Count loop
         declare
            N    : constant Natural := Natural'Min (Chunk, Count - Done);
            Last : Stream_Element_Offset;
         begin
            Stream_IO.Read (F, Buf (1 .. Row * Stream_Element_Offset (N)), Last);
            if Last < Row * Stream_Element_Offset (N) then
               raise Meddb.Error with "EEGLAB data file is shorter than nbchan * pnts * trials";
            end if;
            for T in 0 .. N - 1 loop
               for C in 0 .. Nbchan - 1 loop
                  declare
                     B : constant Stream_Element_Offset :=
                       Stream_Element_Offset (T) * Row + Stream_Element_Offset (C) * 4 + 1;
                     W : constant Word :=
                       Word (Buf (B)) or Interfaces.Shift_Left (Word (Buf (B + 1)), 8)
                       or Interfaces.Shift_Left (Word (Buf (B + 2)), 16)
                       or Interfaces.Shift_Left (Word (Buf (B + 3)), 24);
                  begin
                     Out_Ch (C + 1).Append (Long_Float (To_F32 (W)));
                  end;
               end loop;
            end loop;
            Done := Done + N;
         end;
      end loop;
      Stream_IO.Close (F);
   exception
      when Stream_IO.Name_Error | Stream_IO.Use_Error =>
         raise Meddb.Error with "cannot open EEGLAB data file " & Path;
   end Read_Fdt;

   function Find_Data_File (Set_Path, Stored : String) return String is
      Dir  : constant String := Ada.Directories.Containing_Directory (Set_Path);
      Base : constant String := Ada.Directories.Base_Name (Set_Path);
   begin
      if Stored /= "" then
         declare
            Simple : constant String := Ada.Directories.Simple_Name (Stored);
            Here   : constant String := Ada.Directories.Compose (Dir, Simple);
         begin
            if Ada.Directories.Exists (Here) then
               return Here;
            end if;
         end;
      end if;
      --  The .set may have been renamed: try a sibling with the same stem.
      if Ada.Directories.Exists (Ada.Directories.Compose (Dir, Base, "fdt")) then
         return Ada.Directories.Compose (Dir, Base, "fdt");
      end if;
      raise Meddb.Error with "EEGLAB data file " & Stored & " not found next to " & Set_Path;
   end Find_Data_File;

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording)
   is
      Keep   : Holder;
      Name   : chars_ptr;
      Set    : aliased Set_Ptr := Null_Set;
   begin
      Rec := (others => <>);
      if not Ada.Directories.Exists (Path) then
         raise Meddb.Error with "cannot open " & Path;
      end if;
      if Is_Hdf5 (Path) then
         raise Meddb.Error with
           "MATLAB v7.3 (HDF5) EEGLAB .set files are not supported yet; " &
           "re-save with pop_saveset(..., 'version', '7') or export to .fdt";
      end if;
      Name := New_String (Path);
      if C_Open (Name, Set'Access) /= 0 then
         Free (Name);
         raise Meddb.Error with "cannot read EEGLAB dataset: " & S (C_Error);
      end if;
      Free (Name);
      Keep.Set := Set;
      declare
         Nbchan : constant Positive := Positive (C_Nbchan (Keep.Set));
         Pnts   : constant Long_Long_Integer := Long_Long_Integer (C_Pnts (Keep.Set));
         Trials : constant Positive := Positive (C_Trials (Keep.Set));
         Fs     : constant Long_Float := Long_Float (C_Srate (Keep.Set));
         Total  : constant Long_Long_Integer := Pnts * Long_Long_Integer (Trials);
         Inline : constant Boolean := C_Inline (Keep.Set) /= 0;
         Load   : Boolean;
         Span   : Long_Float;
         First  : Long_Long_Integer := 0;
         Count  : Long_Long_Integer := 0;
         Data   : Types.Sample_List.Vector;
      begin
         Rec.Name := To_Unbounded_String (Ada.Directories.Simple_Name (Path));
         Rec.Format_Name := To_Unbounded_String ("eeglab");
         Rec.Source := To_Unbounded_String (Path);
         Rec.Duration := Long_Float (Total) / Fs;
         if S (C_Setname (Keep.Set)) /= "" then
            Rec.Comments.Append (To_Unbounded_String ("setname: " & S (C_Setname (Keep.Set))));
         end if;
         if S (C_Ref (Keep.Set)) /= "" then
            Rec.Comments.Append (To_Unbounded_String ("reference: " & S (C_Ref (Keep.Set))));
         end if;
         Rec.Comments.Append (To_Unbounded_String
           ("layout: nbchan=" & Types.Trim (Positive'Image (Nbchan)) &
            " pnts=" & Types.Trim (Long_Long_Integer'Image (Pnts)) &
            " trials=" & Types.Trim (Positive'Image (Trials)) &
            (if Inline then " data=inline"
             else " data=" & S (C_Data_File (Keep.Set)) & " (float32 LE)")));
         if Trials > 1 then
            Rec.Comments.Append (To_Unbounded_String
              ("epoched dataset: trials are concatenated in time; xmin=" &
               Types.Format_Number (Long_Float (C_Xmin (Keep.Set))) & " s per epoch"));
         end if;

         Types.Decide_Load (Rec.Duration, Fs, Req, Load, Span);
         if Load then
            First := Types.Start_Index (Fs, Req.Start);
            Count := Types.Sample_Count (Fs, Span, Total, Req.Start);
         end if;
         for C in 1 .. Nbchan loop
            Data.Append (Types.Sample_Vectors.Empty_Vector);
         end loop;
         if Count > 0 then
            if Inline then
               declare
                  Chunk : constant := 65_536;
                  Buf   : aliased Double_Array (0 .. Chunk - 1);
                  Done  : Long_Long_Integer;
               begin
                  for C in 1 .. Nbchan loop
                     Done := 0;
                     while Done < Count loop
                        declare
                           N : constant Natural :=
                             Natural (Long_Long_Integer'Min (Chunk, Count - Done));
                        begin
                           if C_Read_Inline (Keep.Set, int (C - 1), long_long (First + Done),
                                             int (N), Buf'Address) < 0
                           then
                              raise Meddb.Error with
                                "EEGLAB inline read failed: " & S (C_Error);
                           end if;
                           for K in 0 .. N - 1 loop
                              Data (C).Append (Long_Float (Buf (K)));
                           end loop;
                           Done := Done + Long_Long_Integer (N);
                        end;
                     end loop;
                  end loop;
               end;
            else
               declare
                  File : constant String :=
                    Find_Data_File (Path, S (C_Data_File (Keep.Set)));
                  Need : constant Long_Long_Integer :=
                    Total * Long_Long_Integer (Nbchan) * 4;
               begin
                  if Long_Long_Integer (Ada.Directories.Size (File)) < Need then
                     raise Meddb.Error with
                       "EEGLAB data file " & File & " has" &
                       Ada.Directories.File_Size'Image (Ada.Directories.Size (File)) &
                       " bytes; nbchan * pnts * trials * 4 =" &
                       Long_Long_Integer'Image (Need);
                  end if;
                  Rec.Comments.Append (To_Unbounded_String
                    ("data file: " & Ada.Directories.Simple_Name (File) &
                     Ada.Directories.File_Size'Image (Ada.Directories.Size (File)) &
                     " bytes = " & Types.Trim (Positive'Image (Nbchan)) & " ch x" &
                     Long_Long_Integer'Image (Total) & " points x 4"));
                  Read_Fdt (File, Nbchan, First, Natural (Count), Data);
               end;
            end if;
         end if;

         for C in 1 .. Nbchan loop
            declare
               Ch : Types.Channel;
               T  : constant String := S (C_Chantype (Keep.Set, int (C - 1)));
            begin
               Ch.Label := To_Unbounded_String (S (C_Label (Keep.Set, int (C - 1))));
               Ch.Units := To_Unbounded_String ("uV");
               Ch.Sampling_Rate := Fs;
               Ch.Samples_In_File := Total;
               if T /= "" then
                  Ch.Note := To_Unbounded_String ("type " & T);
               end if;
               Types.Add_Channel (Rec, Ch);
               Types.Set_Samples (Rec, C, Data (C));
               if not Load then
                  Ch := Rec.Channels (C);
                  Ch.Note := To_Unbounded_String ("not loaded; pass --duration or --full");
                  Rec.Channels.Replace_Element (C, Ch);
               end if;
            end;
         end loop;
         Rec.Window_Start := Long_Float (First) / Fs;
         Rec.Window_Duration := Long_Float (Count) / Fs;

         declare
            W0 : constant Long_Float := Rec.Window_Start;
            W1 : constant Long_Float := W0 + Rec.Window_Duration;
            N  : constant Natural := Natural (C_Nevents (Keep.Set));
         begin
            Rec.Annotations_In_File := N + (if Trials > 1 then Trials - 1 else 0);
            for E in 0 .. N - 1 loop
               declare
                  A : Types.Annotation;
               begin
                  --  EEGLAB latencies are 1-based sample points.
                  A.Onset := (Long_Float (C_Event_Latency (Keep.Set, int (E))) - 1.0) / Fs;
                  A.Duration := Long_Float (C_Event_Duration (Keep.Set, int (E))) / Fs;
                  if A.Duration < 0.0 then
                     A.Duration := 0.0;
                  end if;
                  A.Label := To_Unbounded_String (S (C_Event_Type (Keep.Set, int (E))));
                  A.Description := To_Unbounded_String
                    ("EEGLAB event latency " &
                     Types.Format_Number (Long_Float (C_Event_Latency (Keep.Set, int (E)))));
                  if Count = 0 or else (A.Onset + A.Duration >= W0 and then A.Onset <= W1) then
                     Rec.Annotations.Append (A);
                  end if;
               end;
            end loop;
            for T in 1 .. Trials - 1 loop
               declare
                  A : Types.Annotation;
               begin
                  A.Onset := Long_Float (Pnts) * Long_Float (T) / Fs;
                  A.Label := To_Unbounded_String
                    ("epoch" & Positive'Image (T + 1));
                  A.Description := To_Unbounded_String ("start of epoch" & Positive'Image (T + 1));
                  if Count = 0 or else (A.Onset >= W0 and then A.Onset <= W1) then
                     Rec.Annotations.Append (A);
                  end if;
               end;
            end loop;
            By_Onset.Sort (Rec.Annotations);
         end;
      end;
   end Read;

end Meddb.Eeglab;
