--  Unit tests for Meddb.Json, Types.To_Float and Meddb.Csv. Fixtures are
--  generated here (no downloads): a plain CSV, a time-column TSV, an
--  OpenSignals file, and a meddb export round-trip with mixed rates.
with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.Csv;
with Meddb.Export;
with Meddb.Json;
with Meddb.Types;

procedure Test_Csv is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   use type Meddb.Types.Sample_Vectors.Vector;
   use type Meddb.Json.Kind;

   Failures : Natural := 0;
   Dir      : constant String := "tests/obj/csv-fixtures";

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if Condition then
         Put_Line ("ok: " & Message);
      else
         Put_Line ("FAIL: " & Message);
         Failures := Failures + 1;
      end if;
   end Check;

   procedure Write (Name : String; Lines : String) is
      F : File_Type;
   begin
      Create (F, Out_File, Dir & "/" & Name);
      Put (F, Lines);
      Close (F);
   end Write;

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) < 1.0e-6);

   Full : constant Meddb.Types.Read_Request := (Start => 0.0, Duration => -1.0, Full => True);
   LF   : constant String := (1 => ASCII.LF);
   HT   : constant String := (1 => ASCII.HT);

   procedure Test_Json is
      D : Meddb.Json.Document;
      R : Meddb.Json.Ref;
   begin
      Meddb.Json.Parse
        ("{""a"": [1, -2.5e3, true, null, ""x\""y\u00e9""], ""b"": {""c"": 3}}", D);
      R := Meddb.Json.Root (D);
      Check (Meddb.Json.Length (D, R) = 2, "json object members");
      declare
         A : constant Meddb.Json.Ref := Meddb.Json.Member (D, R, "a");
      begin
         Check (Meddb.Json.Number (D, Meddb.Json.Element (D, A, 2)) = -2500.0, "json exponent");
         Check (Meddb.Json.Bool (D, Meddb.Json.Element (D, A, 3)), "json true");
         Check (Meddb.Json.Kind_Of (D, Meddb.Json.Element (D, A, 4)) = Meddb.Json.J_Null,
                "json null");
         Check (Meddb.Json.Text (D, Meddb.Json.Element (D, A, 5)) =
                  "x""y" & Character'Val (16#C3#) & Character'Val (16#A9#),
                "json escapes and utf-8");
      end;
      Check (Meddb.Json.Number_Or (D, Meddb.Json.Member (D, R, "b"), "c", 0.0) = 3.0,
             "json nested number");
      Check (Meddb.Json.Number_Or (D, R, "missing", 7.0) = 7.0, "json default");
      begin
         Meddb.Json.Parse ("{""a"": [1, 2}", D);
         Check (False, "json rejects bad input");
      exception
         when Meddb.Error => Check (True, "json rejects bad input");
      end;
   end Test_Json;

   procedure Test_To_Float is
   begin
      Check (Meddb.Types.To_Float ("5") = 5.0, "to_float integer");
      Check (Meddb.Types.To_Float ("-.5") = -0.5, "to_float leading point");
      Check (Meddb.Types.To_Float ("2.") = 2.0, "to_float trailing point");
      Check (Near (Meddb.Types.To_Float ("1e-3"), 0.001), "to_float exponent without point");
      Check (Meddb.Types.To_Float ("+3.25E+02") = 325.0, "to_float signed exponent");
      declare
         V : constant Long_Float := Meddb.Types.To_Float ("NaN");
      begin
         Check (V /= V, "to_float nan");
      end;
      begin
         Check (Meddb.Types.To_Float ("abc") = 0.0, "to_float rejects text");
      exception
         when Constraint_Error => Check (True, "to_float rejects text");
      end;
   end Test_To_Float;

   procedure Test_Plain is
      Rec : Meddb.Types.Recording;
   begin
      Write ("plain.csv",
             "ECG (mV),EDA [uS],note" & LF &
             "0.1,13,a" & LF & "0.2,14,b" & LF & "0.3,15,c" & LF & "0.4,16,d" & LF);
      begin
         Meddb.Csv.Read (Dir & "/plain.csv", Full, 0.0, Rec);
         Check (False, "plain csv without --rate is refused");
      exception
         when Meddb.Error => Check (True, "plain csv without --rate is refused");
      end;
      Meddb.Csv.Read (Dir & "/plain.csv", Full, 2.0, Rec);
      Check (Natural (Rec.Channels.Length) = 2, "plain csv drops the text column");
      Check (Rec.Channels (1).Label = "ECG" and then Rec.Channels (1).Units = "mV",
             "units from (mV)");
      Check (Rec.Channels (2).Label = "EDA" and then Rec.Channels (2).Units = "uS",
             "units from [uS]");
      Check (Rec.Channels (1).Sampling_Rate = 2.0, "plain csv rate from --rate");
      Check (Near (Rec.Duration, 2.0), "plain csv duration");
      Check (Natural (Rec.Samples (2).Length) = 4
               and then Rec.Samples (2) (4) = 16.0, "plain csv samples");
   end Test_Plain;

   procedure Test_Time_Column is
      Rec : Meddb.Types.Recording;
   begin
      Write ("timed.tsv",
             "# comment line" & LF &
             "time" & HT & "RSP" & LF &
             "10.00" & HT & "1" & LF & "10.25" & HT & "2" & LF &
             "10.50" & HT & "3" & LF & "10.75" & HT & "4" & LF);
      Meddb.Csv.Read (Dir & "/timed.tsv", Full, 0.0, Rec);
      Check (To_String (Rec.Format_Name) = "tsv", "tsv format");
      Check (Natural (Rec.Channels.Length) = 1, "time column is not a channel");
      Check (Near (Rec.Channels (1).Sampling_Rate, 4.0), "rate from time column");
      Check (Near (Rec.Window_Start, 10.0), "origin from time column");
      Check (not Rec.Comments.Is_Empty, "comment kept");
   end Test_Time_Column;

   procedure Test_OpenSignals is
      Rec : Meddb.Types.Recording;
   begin
      Write ("os.txt",
             "# OpenSignals Text File Format" & LF &
             "# {""00:11"": {""sensor"": [""ECG"", ""RAW""], ""device"": ""bitalino""," &
             " ""column"": [""nSeq"", ""I1"", ""A1"", ""A2""], ""sampling rate"": 100," &
             " ""label"": [""A1"", ""A2""], ""resolution"": [4, 1, 10, 10]," &
             " ""date"": ""2016-6-11"", ""time"": ""7:3:47.29""}}" & LF &
             "# EndOfHeader" & LF &
             "0" & HT & "1" & HT & "512" & HT & "496" & HT & LF &
             "1" & HT & "1" & HT & "768" & HT & "497" & HT & LF);
      Meddb.Csv.Read (Dir & "/os.txt", Full, 0.0, Rec);
      Check (To_String (Rec.Format_Name) = "opensignals", "opensignals format");
      Check (Natural (Rec.Channels.Length) = 2, "opensignals analog labels only");
      Check (Rec.Channels (2).Label = "A2", "opensignals A2 label");
      Check (Rec.Channels (2).Sampling_Rate = 100.0, "opensignals sampling rate");
      Check (Rec.Samples (2) (1) = 496.0, "opensignals raw sensor kept raw");
      Check (Rec.Channels (1).Units = "mV", "opensignals ECG converted to mV");
      Check (Near (Rec.Samples (1) (1), 0.0), "BITalino ECG mid-scale is 0 mV");
      Check (Near (Rec.Samples (1) (2), 0.25 * 3.3 / 1100.0 * 1000.0),
             "BITalino ECG transfer function");
   end Test_OpenSignals;

   procedure Test_Round_Trip is
      Src, Back : Meddb.Types.Recording;
      Fast, Slow : Meddb.Types.Channel;
      A, B : Meddb.Types.Sample_Vectors.Vector;
      Ann : Meddb.Types.Annotation;
   begin
      Src.Name := To_Unbounded_String ("mixed");
      Src.Format_Name := To_Unbounded_String ("synthetic");
      Src.Window_Start := 2.0;
      Fast.Label := To_Unbounded_String ("ECG");
      Fast.Units := To_Unbounded_String ("mV");
      Fast.Sampling_Rate := 8.0;
      Slow.Label := To_Unbounded_String ("RESP");
      Slow.Units := To_Unbounded_String ("au");
      Slow.Sampling_Rate := 3.0;
      Slow.Kind := To_Unbounded_String ("resp");
      Slow.Hidden := True;
      for I in 1 .. 16 loop
         A.Append (Long_Float (I) * 0.125);
      end loop;
      for I in 1 .. 6 loop
         B.Append (Long_Float (-I));
      end loop;
      Meddb.Types.Add_Channel (Src, Fast);
      Meddb.Types.Add_Channel (Src, Slow);
      Meddb.Types.Set_Samples (Src, 1, A);
      Meddb.Types.Set_Samples (Src, 2, B);
      Ann.Onset := 2.5;
      Ann.Label := To_Unbounded_String ("N");
      Src.Annotations.Append (Ann);
      Src.Annotations_In_File := 1;
      Meddb.Export.Write (Src, Dir & "/rt");
      Meddb.Csv.Read (Dir & "/rt.csv", Full, 0.0, Back);
      Check (To_String (Back.Format_Name) = "meddb-export", "export detected by sidecar");
      Check (Natural (Back.Channels.Length) = 2, "round-trip channel count");
      Check (Back.Channels (1).Sampling_Rate = 8.0
               and then Back.Channels (2).Sampling_Rate = 3.0, "round-trip rates");
      Check (Back.Samples (1) = A, "round-trip fast samples");
      Check (Back.Samples (2) = B, "round-trip slow samples at native rate");
      Check (Back.Channels (2).Units = "au", "round-trip units");
      Check (Back.Channels (2).Kind = "resp" and then Back.Channels (2).Hidden
               and then Back.Channels (1).Kind = "" and then not Back.Channels (1).Hidden,
             "round-trip channel type and hidden flag");
      Check (Near (Back.Window_Start, 2.0), "round-trip window start");
      Check (Natural (Back.Annotations.Length) = 1, "round-trip annotation");
      Meddb.Csv.Read (Dir & "/rt", Full, 0.0, Back);
      Check (Natural (Back.Channels.Length) = 2, "export prefix without .csv");
   end Test_Round_Trip;

begin
   Ada.Directories.Create_Path (Dir);
   Test_Json;
   Test_To_Float;
   Test_Plain;
   Test_Time_Column;
   Test_OpenSignals;
   Test_Round_Trip;
   if Failures > 0 then
      Put_Line ("failures:" & Natural'Image (Failures));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Put_Line ("all csv tests passed");
   end if;
end Test_Csv;
