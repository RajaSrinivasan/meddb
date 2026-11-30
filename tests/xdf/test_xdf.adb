--  Unit tests for Meddb.Mini_Xml and Meddb.Xdf. Uses the committed
--  tests/fixtures/synthetic.xdf (tests/fixtures/make_xdf.py) and files
--  derived from it here (truncated copy, bad magic). Run from the repo root.
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.Mini_Xml;
with Meddb.Types;
with Meddb.Xdf;

procedure Test_Xdf is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   use type Meddb.Mini_Xml.Node;

   package X renames Meddb.Mini_Xml;

   Failures : Natural := 0;
   Dir      : constant String := "tests/obj/xdf-fixtures";
   Fixture  : constant String := "tests/fixtures/synthetic.xdf";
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

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) < 1.0e-9);
   function Is_NaN (A : Long_Float) return Boolean is (A /= A);

   function Find (Rec : Meddb.Types.Recording; Label : String) return Natural is
   begin
      for I in Rec.Channels.First_Index .. Rec.Channels.Last_Index loop
         if To_String (Rec.Channels (I).Label) = Label then
            return I;
         end if;
      end loop;
      return 0;
   end Find;

   function Has_Comment (Rec : Meddb.Types.Recording; Part : String) return Boolean is
   begin
      for C of Rec.Comments loop
         if Index (C, Part) > 0 then
            return True;
         end if;
      end loop;
      return False;
   end Has_Comment;

   procedure Test_Xml is
      D : X.Document;
      R : X.Node;
   begin
      X.Parse ("<?xml version=""1.0""?><!-- c --><info a=""1""><name>a &amp; b &lt;c&gt; &#65;&#x42;</name>" &
               "<desc><channels><channel><label>Fp1</label></channel><channel><label>" &
               "<![CDATA[x<y]]></label></channel></channels></desc><e/></info>", D);
      R := X.Root (D);
      Check (X.Name (D, R) = "info", "xml root");
      Check (X.Path_Text (D, R, "name") = "a & b <c> AB", "xml entities");
      declare
         C : X.Node := X.First_Child (D, X.Path (D, R, "desc/channels"), "channel");
         N : Natural := 0;
      begin
         while C /= X.No_Node loop
            N := N + 1;
            if N = 2 then
               Check (X.Path_Text (D, C, "label") = "x<y", "xml CDATA");
            end if;
            C := X.Next_Sibling (D, C, "channel");
         end loop;
         Check (N = 2, "xml sibling iteration");
      end;
      Check (X.Path (D, R, "e") /= X.No_Node and then X.Path_Text (D, R, "e") = "",
             "xml empty element");
      Check (X.Path_Text (D, R, "missing", "dflt") = "dflt", "xml default");
      begin
         X.Parse ("<a><b></a>", D);
         Check (False, "xml mismatched tag rejected");
      exception
         when Meddb.Error =>
            Check (True, "xml mismatched tag rejected");
      end;
   end Test_Xml;

   procedure Test_Synthetic is
      Rec : Meddb.Types.Recording;
   begin
      Meddb.Xdf.Read (Fixture, Full, Rec);
      Check (To_String (Rec.Format_Name) = "xdf", "format");
      Check (Natural (Rec.Channels.Length) = 4, "4 channels (3 + empty Idle)");
      Check (Near (Rec.Duration, 2.0), "duration 2 s");
      Check (To_String (Rec.Start_Time) = "2026-11-30T09:00:00+0000", "file datetime");
      declare
         C1   : constant Natural := Find (Rec, "Synth/ch1");
         C2   : constant Natural := Find (Rec, "Synth/ch2");
         Slow : constant Natural := Find (Rec, "Slow/flow");
         Idle : constant Natural := Find (Rec, "Idle/ch1");
         Ok   : Boolean := True;
      begin
         Check (C1 > 0 and then C2 > 0 and then Slow > 0 and then Idle > 0, "channel labels");
         Check (To_String (Rec.Channels (C1).Units) = "uV", "microvolts -> uV");
         Check (To_String (Rec.Channels (Slow).Units) = "L/s", "units kept");
         Check (Rec.Channels (C1).Samples_In_File = 100, "int32 stream sample count");
         Check (Natural (Rec.Samples (C1).Length) = 100, "50 Hz grid length");
         Check (Natural (Rec.Samples (Slow).Length) = 20, "10 Hz grid length");
         for K in 0 .. 99 loop
            Ok := Ok and then Near (Rec.Samples (C1) (K + 1), Long_Float (K))
              and then Near (Rec.Samples (C2) (K + 1), Long_Float (-1000 * K));
         end loop;
         Check (Ok, "clock-corrected int32 values on the grid (deduced stamps)");
         Ok := True;
         for K in 0 .. 19 loop
            Ok := Ok and then Near (Rec.Samples (Slow) (K + 1), 0.25 * Long_Float (K));
         end loop;
         Check (Ok, "double64 values on the grid");
         Check (not Rec.Channels (Idle).Loaded, "empty stream not loaded");
      end;
      Check (Rec.Annotations_In_File = 4, "4 events (string + irregular numeric)");
      Check (Natural (Rec.Annotations.Length) = 4, "events in window");
      if Natural (Rec.Annotations.Length) = 4 then
         Check (Near (Rec.Annotations (1).Onset, 0.2)
                and then To_String (Rec.Annotations (1).Label) = "start | A",
                "multi-channel string marker");
         Check (To_String (Rec.Annotations (2).Label) = "-5", "int8 irregular sample");
         Check (To_String (Rec.Annotations (3).Label) = "stop & go | B", "marker text");
         Check (To_String (Rec.Annotations (3).Channel) = "Events", "marker stream name");
      end if;
      Check (Has_Comment (Rec, "name=Synth type=EEG channels=2 format=int32 nominal_srate=50 samples=100"),
             "stream summary comment");
      Check (Natural (Rec.Structure.Length) = 5, "5 streams listed");
   end Test_Synthetic;

   procedure Test_No_Sync is
      Rec : Meddb.Types.Recording;
      Slow : Natural;
   begin
      Meddb.Xdf.Read (Fixture, Full, Rec, (Synchronize_Clocks => False, Dejitter => True));
      --  Without the 0.5 s offset, Synth starts at 1000.0 and Slow 0.5 s later.
      Check (Near (Rec.Duration, 2.5), "unsynchronized duration");
      Slow := Find (Rec, "Slow/flow");
      Check (Is_NaN (Rec.Samples (Slow) (1)) and then Is_NaN (Rec.Samples (Slow) (5)),
             "NaN before a stream starts");
      Check (Near (Rec.Samples (Slow) (6), 0.0) and then Near (Rec.Samples (Slow) (7), 0.25),
             "values after the stream starts");
   end Test_No_Sync;

   procedure Test_Window is
      Rec : Meddb.Types.Recording;
      C1  : Natural;
   begin
      Meddb.Xdf.Read (Fixture, (Start => 1.0, Duration => 0.5, Full => False), Rec);
      C1 := Find (Rec, "Synth/ch1");
      Check (Natural (Rec.Samples (C1).Length) = 25, "window length");
      Check (Near (Rec.Samples (C1) (1), 50.0), "window starts at 1 s");
      Check (Near (Rec.Window_Start, 1.0), "window start");
      Check (Natural (Rec.Annotations.Length) = 2, "only events inside the window");
   end Test_Window;

   procedure Copy_Prefix (From, To : String; Bytes : Natural; Magic : String := "") is
      use Ada.Streams;
      I, O : Stream_IO.File_Type;
      Buf  : Stream_Element_Array (1 .. Stream_Element_Offset (Bytes));
      Last : Stream_Element_Offset;
   begin
      Stream_IO.Open (I, Stream_IO.In_File, From);
      Stream_IO.Read (I, Buf, Last);
      Stream_IO.Close (I);
      for K in Magic'Range loop
         Buf (Stream_Element_Offset (K - Magic'First + 1)) :=
           Stream_Element (Character'Pos (Magic (K)));
      end loop;
      Stream_IO.Create (O, Stream_IO.Out_File, To);
      Stream_IO.Write (O, Buf (1 .. Last));
      Stream_IO.Close (O);
   end Copy_Prefix;

   procedure Test_Damaged is
      Rec : Meddb.Types.Recording;
   begin
      Copy_Prefix (Fixture, Dir & "/truncated.xdf", 2000);
      Meddb.Xdf.Read (Dir & "/truncated.xdf", Full, Rec);
      Check (Has_Comment (Rec, "truncated"), "truncated file is read up to the cut");
      Check (Find (Rec, "Synth/ch1") > 0, "truncated file keeps its streams");
      Copy_Prefix (Fixture, Dir & "/bad.xdf", 100, Magic => "XDF?");
      begin
         Meddb.Xdf.Read (Dir & "/bad.xdf", Full, Rec);
         Check (False, "bad magic rejected");
      exception
         when Meddb.Error =>
            Check (True, "bad magic rejected");
      end;
   end Test_Damaged;

begin
   Ada.Directories.Create_Path (Dir);
   Test_Xml;
   Test_Synthetic;
   Test_No_Sync;
   Test_Window;
   Test_Damaged;
   if Failures > 0 then
      Put_Line (Natural'Image (Failures) & " xdf test(s) failed");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Put_Line ("all xdf tests passed");
   end if;
end Test_Xdf;
