--  Unit tests for Meddb.Acq. Uses the committed synthetic files from
--  tests/fixtures/make_acq.py (revision 45 little-endian uncompressed and
--  revision 84 big-endian zlib-compressed, same recording), damaged copies
--  made here, and the bioread physio files when scripts/download_acq.sh has
--  fetched them (reference values from bioread 3.x). Run from the repo root.
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.Acq;
with Meddb.Types;

procedure Test_Acq is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;

   Failures : Natural := 0;
   Dir      : constant String := "tests/obj/acq-fixtures";
   V3       : constant String := "tests/fixtures/synthetic-v3.acq";
   V4       : constant String := "tests/fixtures/synthetic-v4.acq";
   Full     : constant Meddb.Types.Read_Request :=
     (Start => 0.0, Duration => -1.0, Full => True);

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if Condition then
         Put_Line ("ok: " & Message);
      else
         Put_Line ("FAIL: " & Message);
         Failures := Failures + 1;
      end if;
   end Check;

   function Near (A, B : Long_Float; Tol : Long_Float := 1.0e-9) return Boolean is
     (abs (A - B) <= Tol * Long_Float'Max (1.0, abs B));

   function Has_Comment (Rec : Meddb.Types.Recording; Part : String) return Boolean is
   begin
      for C of Rec.Comments loop
         if Index (C, Part) > 0 then
            return True;
         end if;
      end loop;
      return False;
   end Has_Comment;

   function Sample (Rec : Meddb.Types.Recording; Ch, K : Positive) return Long_Float is
     (Rec.Samples (Ch) (K));

   procedure Test_Synthetic (Path, Tag : String; Compressed : Boolean) is
      Rec : Meddb.Types.Recording;
      Ok  : Boolean := True;
   begin
      Meddb.Acq.Read (Path, Full, Rec);
      Check (Natural (Rec.Channels.Length) = 3, Tag & ": three channels");
      Check (To_String (Rec.Channels (1).Label) = "Pressure"
             and then To_String (Rec.Channels (1).Units) = "mmHg", Tag & ": name and units");
      Check (To_String (Rec.Channels (2).Units) = "L/s", Tag & ": float channel units");
      Check (Rec.Channels (1).Sampling_Rate = 1000.0
             and then Rec.Channels (2).Sampling_Rate = 250.0
             and then Rec.Channels (3).Sampling_Rate = 100.0, Tag & ": per-channel rates from dividers");
      Check (Rec.Duration = 1.0, Tag & ": duration");
      Check (Natural (Rec.Samples (1).Length) = 1000
             and then Natural (Rec.Samples (2).Length) = 250
             and then Natural (Rec.Samples (3).Length) = 100, Tag & ": all samples loaded");
      for K in 0 .. 999 loop
         Ok := Ok and then Sample (Rec, 1, K + 1) = 0.5 * Long_Float (K mod 200 - 100) - 1.0;
      end loop;
      for K in 0 .. 249 loop
         Ok := Ok and then Sample (Rec, 2, K + 1) = 0.25 * Long_Float (K);
      end loop;
      for K in 0 .. 99 loop
         Ok := Ok and then Sample (Rec, 3, K + 1) = Long_Float (-K);
      end loop;
      Check (Ok, Tag & ": every sample value (int16 scale/offset, float64)");
      Check (Has_Comment (Rec, (if Compressed then "zlib-compressed" else "uncompressed")),
             Tag & ": compression noted");
      Check (Has_Comment (Rec, (if Compressed then "big-endian" else "little-endian")),
             Tag & ": byte order noted");
      Check (Rec.Annotations_In_File = 4, Tag & ": four markers in file");
      Check (Natural (Rec.Annotations.Length) = 3, Tag & ": out-of-range marker not shown");
      Check (Has_Comment (Rec, "outside the recording"), Tag & ": out-of-range marker reported");
      if Natural (Rec.Annotations.Length) = 3 then
         Check (To_String (Rec.Annotations (1).Label) = "Start"
                and then Rec.Annotations (1).Onset = 0.0, Tag & ": first marker");
         Check (Near (Rec.Annotations (2).Onset, 0.5), Tag & ": marker time from base rate");
         Check (To_String (Rec.Annotations (3).Label) = "Late " & Character'Val (16#C3#) &
                  Character'Val (16#A9#), Tag & ": marker text as UTF-8");
         if Compressed then
            Check (To_String (Rec.Annotations (2).Channel) = "Flow", Tag & ": marker channel");
         end if;
      end if;
   end Test_Synthetic;

   procedure Test_Window (Path, Tag : String) is
      Rec : Meddb.Types.Recording;
   begin
      Meddb.Acq.Read (Path, (Start => 0.33, Duration => 0.2, Full => False), Rec);
      --  aligned down to a slot all three dividers share (20 samples)
      Check (Near (Rec.Window_Start, 0.32), Tag & ": window start aligned");
      Check (Sample (Rec, 1, 1) = 0.5 * Long_Float (320 mod 200 - 100) - 1.0,
             Tag & ": window first fast sample");
      Check (Sample (Rec, 2, 1) = 0.25 * 80.0, Tag & ": window first float sample");
      Check (Sample (Rec, 3, 1) = -32.0, Tag & ": window first slow sample");
      Check (Natural (Rec.Samples (1).Length) = 210, Tag & ": window covers the requested end");
      Check (Natural (Rec.Annotations.Length) = 1
             and then To_String (Rec.Annotations (1).Label) = "Mid", Tag & ": window markers");
   end Test_Window;

   procedure Copy_Prefix (From, To : String; Bytes : Natural) is
      use Ada.Streams;
      I, O : Stream_IO.File_Type;
      Buf  : Stream_Element_Array (1 .. Stream_Element_Offset (Bytes));
      Last : Stream_Element_Offset;
   begin
      Stream_IO.Open (I, Stream_IO.In_File, From);
      Stream_IO.Read (I, Buf, Last);
      Stream_IO.Close (I);
      Stream_IO.Create (O, Stream_IO.Out_File, To);
      Stream_IO.Write (O, Buf (1 .. Last));
      Stream_IO.Close (O);
   end Copy_Prefix;

   procedure Expect_Error (Path, Message : String) is
      Rec : Meddb.Types.Recording;
   begin
      Meddb.Acq.Read (Path, Full, Rec);
      Check (False, Message);
   exception
      when Meddb.Error =>
         Check (True, Message);
   end Expect_Error;

   procedure Test_Damaged is
   begin
      Copy_Prefix (V3, Dir & "/short-v3.acq", 3000);
      Expect_Error (Dir & "/short-v3.acq", "truncated uncompressed file rejected");
      Copy_Prefix (V4, Dir & "/short-v4.acq", 2300);
      Expect_Error (Dir & "/short-v4.acq", "truncated compressed file rejected");
      Expect_Error ("tests/fixtures/synthetic.xdf", "non-ACQ file rejected");
      Expect_Error (Dir & "/missing.acq", "missing file rejected");
   end Test_Damaged;

   --  bioread physio set: the same 4-channel recording in every revision.
   procedure Test_Physio (Name : String) is
      Path : constant String := "data/acq/" & Name;
      Rec  : Meddb.Types.Recording;
   begin
      if not Ada.Directories.Exists (Path) then
         Put_Line ("skip: " & Path & " (run scripts/download_acq.sh)");
         return;
      end if;
      Meddb.Acq.Read (Path, (Start => 0.0, Duration => 1.0, Full => False), Rec);
      Check (Natural (Rec.Channels.Length) = 4, Name & ": 4 channels");
      Check (To_String (Rec.Channels (2).Label) = "EKG - ERS100C"
             and then To_String (Rec.Channels (2).Units) = "mV", Name & ": EKG label and units");
      Check (Rec.Channels (1).Sampling_Rate = 2000.0
             and then Rec.Channels (2).Sampling_Rate = 1000.0
             and then Rec.Channels (3).Sampling_Rate = 3.90625, Name & ": rates 2000/1000/3.90625");
      Check (Rec.Channels (2).Samples_In_File = 61893
             and then Rec.Channels (3).Samples_In_File = 241, Name & ": sample counts");
      Check (Near (Sample (Rec, 1, 1), -100.89643742585938)
             and then Near (Sample (Rec, 1, 101), -101.13124530888662), Name & ": EDA filtered values");
      Check (Near (Sample (Rec, 2, 1), 0.349365234375)
             and then Near (Sample (Rec, 2, 101), 0.00567626953125), Name & ": EKG values");
      Check (Near (Sample (Rec, 3, 1), 0.0823974609375), Name & ": RESP value");
      Check (Near (Sample (Rec, 4, 1), 3.3950807293901875), Name & ": EDA value");
      Check (Rec.Annotations_In_File = 10, Name & ": 10 event markers");
      Meddb.Acq.Read (Path, Full, Rec);
      if Name = "physio-3.8.1-c.acq" then
         Check (Has_Comment (Rec, "beyond 1e30"), Name & ": wild float samples reported");
      end if;
      if Name = "physio-5.0.1-c.acq" then
         --  this file stores marker indices offset by -34304 (bioread agrees)
         Check (Has_Comment (Rec, "outside the recording"), Name & ": bad marker indices reported");
      else
         Check (Natural (Rec.Annotations.Length) = 10
                and then To_String (Rec.Annotations (2).Label) = "Breathe In"
                and then Near (Rec.Annotations (2).Onset, 8618.0 / 2000.0), Name & ": markers");
      end if;
   end Test_Physio;

begin
   Ada.Directories.Create_Path (Dir);
   Test_Synthetic (V3, "v3", Compressed => False);
   Test_Synthetic (V4, "v4", Compressed => True);
   Test_Window (V3, "v3");
   Test_Window (V4, "v4");
   Test_Damaged;
   Test_Physio ("physio-3.8.1.acq");
   Test_Physio ("physio-3.8.1-c.acq");
   Test_Physio ("physio-4.4.0-c.acq");
   Test_Physio ("physio-5.0.1.acq");
   Test_Physio ("physio-5.0.1-c.acq");
   if Failures > 0 then
      Put_Line (Natural'Image (Failures) & " acq test(s) failed");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Put_Line ("all acq tests passed");
   end if;
end Test_Acq;
