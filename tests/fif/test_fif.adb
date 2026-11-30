--  Unit tests for Meddb.Fif. Uses the committed synthetic files from
--  tests/fixtures/make_fif.py (all four buffer types, a skip, annotations,
--  a split pair, gzip), damaged copies made here, and the MNE sample files
--  when scripts/download_fif.sh has fetched them (reference values from
--  mne.io.read_raw_fif 1.13 and mne.find_events). Run from the repo root.
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.Fif;
with Meddb.Types;

procedure Test_Fif is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;

   Failures : Natural := 0;
   Dir      : constant String := "tests/obj/fif-fixtures";
   Fx       : constant String := "tests/fixtures/fif/";
   Plain    : constant String := Fx & "synthetic_raw.fif";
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

   function Near (A, B : Long_Float; Tol : Long_Float := 1.0e-6) return Boolean is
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

   function Label (Rec : Meddb.Types.Recording; Ch : Positive) return String is
     (To_String (Rec.Channels (Ch).Label));

   function Ann (Rec : Meddb.Types.Recording; Text : String) return Long_Float is
   begin
      for A of Rec.Annotations loop
         if To_String (A.Label) = Text then
            return A.Onset;
         end if;
      end loop;
      return -1.0;
   end Ann;

   --  Raw integers written by make_fif.py for sample K (0 .. 99).
   function Stim (K : Natural) return Long_Float is
     (if K in 10 .. 14 then 2.0 elsif K in 24 .. 26 then 4.0 elsif K in 27 .. 29 then 6.0
      elsif K in 70 .. 74 then 3.0 elsif K in 85 .. 99 then 1.0 else 0.0);

   procedure Test_Values (Path, Tag : String; Skip : Boolean) is
      Rec : Meddb.Types.Recording;
      Ok  : Boolean := True;
      Gap : Boolean := True;
   begin
      Meddb.Fif.Read (Path, Full, Rec);
      Check (Natural (Rec.Channels.Length) = 7, Tag & ": seven channels");
      Check (Label (Rec, 1) = "EEG 001" and then Label (Rec, 2) = "EEG Fp1-REF-long"
             and then Label (Rec, 7) = "STI 001", Tag & ": names (long name from DACQ_NAME)");
      Check (To_String (Rec.Channels (1).Units) = "uV" and then To_String (Rec.Channels (3).Units) = "fT"
             and then To_String (Rec.Channels (4).Units) = "fT/cm"
             and then To_String (Rec.Channels (6).Units) = "", Tag & ": display units");
      Check (To_String (Rec.Channels (1).Kind) = "eeg" and then To_String (Rec.Channels (3).Kind) = "mag"
             and then To_String (Rec.Channels (4).Kind) = "grad" and then To_String (Rec.Channels (5).Kind) = "eog"
             and then To_String (Rec.Channels (6).Kind) = "stim", Tag & ": channel types");
      Check (not Rec.Channels (1).Hidden and then not Rec.Channels (5).Hidden
             and then Rec.Channels (3).Hidden and then Rec.Channels (4).Hidden
             and then Rec.Channels (6).Hidden, Tag & ": MEG and stim hidden next to EEG");
      Check (Rec.Channels (1).Sampling_Rate = 100.0, Tag & ": 100 Hz (HPI block's SFREQ ignored)");
      Check (Rec.Duration = 1.0 and then Natural (Rec.Samples (1).Length) = 100, Tag & ": 100 samples");
      Check (To_String (Rec.Start_Time) = "2002-12-03T19:01:11.220100Z", Tag & ": start = meas_date + first_samp");
      for K in 0 .. 99 loop
         if Skip and then K in 40 .. 59 then
            Gap := Gap and then Sample (Rec, 1, K + 1) /= Sample (Rec, 1, K + 1);   --  NaN
         else
            Ok := Ok
              and then Near (Sample (Rec, 1, K + 1), 0.5 * Long_Float (K mod 25 - 12))
              and then Near (Sample (Rec, 2, K + 1), 2.0 * Long_Float (K))
              and then Near (Sample (Rec, 3, K + 1), Long_Float (100 - K))
              and then Near (Sample (Rec, 4, K + 1), 3.0 * Long_Float (K))
              and then Near (Sample (Rec, 5, K + 1), Long_Float ((7 * K) mod 50))
              and then Sample (Rec, 6, K + 1) = Stim (K)
              and then Sample (Rec, 7, K + 1) = (if K in 30 .. 34 then 1.0 else 0.0);
         end if;
      end loop;
      Check (Ok, Tag & ": every sample (raw * cal * range, display units)");
      if Skip then
         Check (Gap, Tag & ": skipped buffer is NaN");
         Check (Near (Ann (Rec, "BAD_ACQ_SKIP"), 0.4), Tag & ": BAD_ACQ_SKIP annotation");
         Check (Near (Ann (Rec, "BAD_blink"), 0.25) and then Near (Ann (Rec, "Stim: on"), 0.9),
                Tag & ": MNE annotations ({COLON} unescaped)");
         Check (Rec.Annotations_In_File = 8, Tag & ": 5 events + 3 annotations");
      end if;
      Check (Has_Comment (Rec, "bad channels: EOG 061"), Tag & ": bad channel listed");
      Check (Near (Ann (Rec, "2"), 0.1) and then Near (Ann (Rec, "4"), 0.24)
             and then Near (Ann (Rec, "6"), 0.27) and then Near (Ann (Rec, "3"), 0.7)
             and then Near (Ann (Rec, "1"), 0.85), Tag & ": stim events as mne.find_events");
   end Test_Values;

   procedure Test_Window is
      Rec : Meddb.Types.Recording;
   begin
      Meddb.Fif.Read (Plain, (Start => 0.6, Duration => 0.2, Full => False), Rec);
      Check (Near (Rec.Window_Start, 0.6) and then Natural (Rec.Samples (1).Length) = 20, "window: 20 samples");
      Check (Near (Sample (Rec, 2, 1), 120.0) and then Near (Sample (Rec, 4, 20), 237.0), "window: float buffer values");
      Check (Natural (Rec.Annotations.Length) = 1 and then Near (Ann (Rec, "3"), 0.7), "window: one event inside");
   end Test_Window;

   procedure Test_No_Orig is
      Rec : Meddb.Types.Recording;
   begin
      Meddb.Fif.Read (Fx & "synthetic_noorig_raw.fif", Full, Rec);
      Check (Near (Ann (Rec, "BAD_blink"), 0.25) and then Near (Ann (Rec, "Stim: on"), 0.9),
             "annotations without orig_time count from the first sample");
   end Test_No_Orig;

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
      Meddb.Fif.Read (Path, Full, Rec);
      Check (False, Message);
   exception
      when Meddb.Error =>
         Check (True, Message);
   end Expect_Error;

   procedure Test_Damaged is
      Rec : Meddb.Types.Recording;
   begin
      --  first part only: the second part's file is absent
      Copy_Prefix (Fx & "synthetic_split_raw.fif", Dir & "/synthetic_split_raw.fif", 100_000);
      Meddb.Fif.Read (Dir & "/synthetic_split_raw.fif", Full, Rec);
      Check (Natural (Rec.Samples (1).Length) = 40 and then Has_Comment (Rec, "not found"),
             "missing split part: first part read, gap reported");
      --  cut inside the third data buffer
      Copy_Prefix (Plain, Dir & "/cut_raw.fif", 3400);
      Meddb.Fif.Read (Dir & "/cut_raw.fif", Full, Rec);
      Check (Natural (Rec.Samples (1).Length) in 40 .. 99 and then Has_Comment (Rec, "truncated"),
             "truncated file: complete buffers read, truncation reported");
      Copy_Prefix (Plain, Dir & "/head_raw.fif", 30);
      Expect_Error (Dir & "/head_raw.fif", "file with no raw data rejected");
      Expect_Error ("tests/fixtures/synthetic.xdf", "non-FIF file rejected");
      Expect_Error (Dir & "/missing.fif", "missing file rejected");
   end Test_Damaged;

   --  MNE testing file (mne/io/tests/data/test_raw.fif), plain and gzip.
   procedure Test_Mne (Name : String) is
      Path : constant String := "data/fif/" & Name;
      Rec  : Meddb.Types.Recording;
   begin
      if not Ada.Directories.Exists (Path) then
         Put_Line ("skip: " & Path & " (run scripts/download_fif.sh)");
         return;
      end if;
      Meddb.Fif.Read (Path, Full, Rec);
      Check (Natural (Rec.Channels.Length) = 376, Name & ": 376 channels");
      Check (Rec.Channels (1).Sampling_Rate = 600.614990234375, Name & ": 600.615 Hz");
      Check (Natural (Rec.Samples (1).Length) = 14400 and then Near (Rec.Duration, 14400.0 / 600.614990234375),
             Name & ": 14400 samples");
      Check (Label (Rec, 1) = "MEG 0113" and then Label (Rec, 316) = "EEG 001"
             and then Label (Rec, 376) = "EOG 061", Name & ": channel names");
      Check (Near (Sample (Rec, 1, 1), 9.643554807784935e-12 * 1.0e13)
             and then Near (Sample (Rec, 1, 101), -2.8930664423354804e-12 * 1.0e13), Name & ": grad values (fT/cm)");
      Check (Near (Sample (Rec, 3, 1), 1.0107422236953385e-13 * 1.0e15)
             and then Near (Sample (Rec, 3, 14400), -2.1478272253525944e-13 * 1.0e15), Name & ": mag values (fT)");
      Check (Near (Sample (Rec, 316, 1), 1.1398925963135298e-05 * 1.0e6)
             and then Near (Sample (Rec, 316, 101), -1.0283813640654671e-05 * 1.0e6)
             and then Near (Sample (Rec, 375, 14400), 7.665637356879529e-05 * 1.0e6), Name & ": EEG values (uV)");
      Check (Near (Sample (Rec, 376, 1), 0.0002856610123558312 * 1.0e6), Name & ": EOG value");
      Check (Rec.Annotations_In_File = 31, Name & ": 31 events (mne.find_events)");
      Check (Near (Ann (Rec, "2"), Long_Float (27977 - 25800) / 600.614990234375), Name & ": first event time");
      Check (To_String (Rec.Start_Time) = "2002-12-03T19:01:53.676071Z", Name & ": start time");
      Check (Has_Comment (Rec, "3 SSP projector"), Name & ": projectors noted, not applied");
   end Test_Mne;

   --  NeuroKit2 resting-state EEG (data/eeg_resting_8min_300hz.fif).
   procedure Test_Neurokit is
      Path : constant String := "data/fif/eeg_resting_8min_300hz.fif";
      Rec  : Meddb.Types.Recording;
   begin
      if not Ada.Directories.Exists (Path) then
         Put_Line ("skip: " & Path & " (run scripts/download_fif.sh without --quick)");
         return;
      end if;
      Meddb.Fif.Read (Path, (Start => 100.0, Duration => 1.0, Full => False), Rec);
      Check (Natural (Rec.Channels.Length) = 127 and then Label (Rec, 1) = "FP1"
             and then Label (Rec, 127) = "EOG", "neurokit: 127 channels");
      Check (Rec.Duration = 480.0 and then Rec.Channels (1).Sampling_Rate = 300.0, "neurokit: 480 s at 300 Hz");
      Check (Near (Sample (Rec, 1, 1), 5.114711472353761e-05 * 1.0e6)
             and then Near (Sample (Rec, 1, 101), 1.5311805672713064e-05 * 1.0e6), "neurokit: FP1 values");
      Check (Near (Sample (Rec, 127, 1), -27.229055404663086 * 1.0e6), "neurokit: EOG value");
      Check (not Rec.Channels (1).Hidden, "neurokit: EEG shown");
      Meddb.Fif.Read (Path, (Start => 0.0, Duration => 1.0, Full => False), Rec);
      Check (Near (Ann (Rec, "Sync(1)"), 0.000667), "neurokit: Sync(1) annotation");
   end Test_Neurokit;

begin
   Ada.Directories.Create_Path (Dir);
   Test_Values (Plain, "plain", Skip => True);
   Test_Values (Fx & "synthetic_raw.fif.gz", "gzip", Skip => True);
   Test_Values (Fx & "synthetic_split_raw.fif", "split", Skip => False);
   Test_Window;
   Test_No_Orig;
   Test_Damaged;
   Test_Mne ("test_raw.fif");
   Test_Mne ("test_raw.fif.gz");
   Test_Neurokit;
   if Failures > 0 then
      Put_Line (Natural'Image (Failures) & " fif test(s) failed");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Put_Line ("all fif tests passed");
   end if;
end Test_Fif;
