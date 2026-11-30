with Ada.Characters.Handling;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Text_IO;

with Meddb.Json;

package body Meddb.Csv is

   use Ada.Strings.Unbounded;
   use type Ada.Containers.Count_Type;

   package Json renames Meddb.Json;

   Zero : Long_Float := 0.0 with Volatile;
   pragma Warnings (Off, Zero);

   function NaN return Long_Float is (0.0 / Zero);

   function Lower (S : String) return String renames
     Ada.Characters.Handling.To_Lower;

   function Starts_With (S, Prefix : String) return Boolean is
     (S'Length >= Prefix'Length
      and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);

   function Ends_With (S, Suffix : String) return Boolean is
     (S'Length >= Suffix'Length
      and then S (S'Last - Suffix'Length + 1 .. S'Last) = Suffix);

   function Strip_CR (S : String) return String is
     (if S'Length > 0 and then S (S'Last) = ASCII.CR
      then S (S'First .. S'Last - 1) else S);

   --  ---------------------------------------------------------------
   --  Splitting

   type Delimiter is (Comma, Tab, Semicolon, Space);

   function Guess (Line : String) return Delimiter is
      Commas, Tabs, Semis : Natural := 0;
   begin
      for C of Line loop
         case C is
            when ',' => Commas := Commas + 1;
            when ASCII.HT => Tabs := Tabs + 1;
            when ';' => Semis := Semis + 1;
            when others => null;
         end case;
      end loop;
      if Tabs > 0 and then Tabs >= Commas and then Tabs >= Semis then
         return Tab;
      elsif Commas > 0 and then Commas >= Semis then
         return Comma;
      elsif Semis > 0 then
         return Semicolon;
      end if;
      return Space;
   end Guess;

   procedure Split
     (Line   : String;
      Delim  : Delimiter;
      Fields : out Types.String_Vectors.Vector)
   is
      Buf    : Unbounded_String;
      Quoted : Boolean := False;
      I      : Natural := Line'First;
      Sep    : constant Character :=
        (case Delim is
            when Comma => ',',
            when Tab => ASCII.HT,
            when Semicolon => ';',
            when Space => ' ');
   begin
      Fields.Clear;
      if Delim = Space then
         declare
            Start : Natural := 0;
         begin
            for J in Line'Range loop
               if Line (J) in ' ' | ASCII.HT then
                  if Start /= 0 then
                     Fields.Append (To_Unbounded_String (Line (Start .. J - 1)));
                     Start := 0;
                  end if;
               elsif Start = 0 then
                  Start := J;
               end if;
            end loop;
            if Start /= 0 then
               Fields.Append (To_Unbounded_String (Line (Start .. Line'Last)));
            end if;
         end;
         return;
      end if;
      while I <= Line'Last loop
         declare
            C : constant Character := Line (I);
         begin
            if Quoted then
               if C = '"' then
                  if I < Line'Last and then Line (I + 1) = '"' then
                     Append (Buf, '"');
                     I := I + 1;
                  else
                     Quoted := False;
                  end if;
               else
                  Append (Buf, C);
               end if;
            elsif C = '"' then
               Quoted := True;
            elsif C = Sep then
               Fields.Append (Buf);
               Buf := Null_Unbounded_String;
            else
               Append (Buf, C);
            end if;
         end;
         I := I + 1;
      end loop;
      Fields.Append (Buf);
      --  OpenSignals rows end with a trailing tab: drop one empty tail.
      if Delim = Tab and then Fields.Length > 1
        and then Types.Trim (To_String (Fields.Last_Element)) = ""
      then
         Fields.Delete_Last;
      end if;
   end Split;

   function Cell (Fields : Types.String_Vectors.Vector; Index : Positive)
                  return Long_Float is
   begin
      if Index > Natural (Fields.Length) then
         return NaN;
      end if;
      declare
         S : constant String := Types.Trim (To_String (Fields (Index)));
      begin
         if S = "" then
            return NaN;
         end if;
         return Types.To_Float (S);
      end;
   exception
      when Constraint_Error =>
         return NaN;
   end Cell;

   function Is_Number (S : String) return Boolean is
      V : Long_Float;
   begin
      V := Types.To_Float (S);
      return V = V or else True;
   exception
      when Constraint_Error =>
         return False;
   end Is_Number;

   --  ---------------------------------------------------------------
   --  A parsed table: columns of samples with a rate each.

   type Column is record
      Label   : Unbounded_String;
      Units   : Unbounded_String;
      Rate    : Long_Float := 0.0;
      Data    : Types.Sample_Vectors.Vector;
      Keep    : Boolean := True;
      Note    : Unbounded_String;
      Kind    : Unbounded_String;
      Hidden  : Boolean := False;
   end record;

   package Column_Vectors is new Ada.Containers.Vectors (Positive, Column);

   procedure Read_Lines
     (Path  : String;
      Lines : out Types.String_Vectors.Vector)
   is
      File : Ada.Text_IO.File_Type;
   begin
      Lines.Clear;
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
      while not Ada.Text_IO.End_Of_File (File) loop
         Lines.Append (To_Unbounded_String (Strip_CR (Ada.Text_IO.Get_Line (File))));
      end loop;
      Ada.Text_IO.Close (File);
   exception
      when Ada.Text_IO.Name_Error | Ada.Text_IO.Use_Error =>
         raise Meddb.Error with "cannot open " & Path;
   end Read_Lines;

   function Read_Text (Path : String) return String is
      Lines : Types.String_Vectors.Vector;
      All_Text : Unbounded_String;
   begin
      Read_Lines (Path, Lines);
      for L of Lines loop
         Append (All_Text, L);
         Append (All_Text, ASCII.LF);
      end loop;
      return To_String (All_Text);
   end Read_Text;

   --  "ECG (mV)" / "ECG [mV]" -> label ECG, units mV.
   procedure Label_Units (Header : String; Label, Units : out Unbounded_String) is
      H : constant String := Types.Trim (Header);
   begin
      Label := To_Unbounded_String (H);
      Units := Null_Unbounded_String;
      if H'Length >= 3 and then H (H'Last) in ')' | ']' then
         declare
            Open : constant Character := (if H (H'Last) = ')' then '(' else '[');
            P    : constant Natural := Ada.Strings.Fixed.Index
              (H, (1 => Open), Ada.Strings.Backward);
         begin
            if P > H'First then
               Label := To_Unbounded_String (Types.Trim (H (H'First .. P - 1)));
               Units := To_Unbounded_String (Types.Trim (H (P + 1 .. H'Last - 1)));
            end if;
         end;
      end if;
   end Label_Units;

   --  ---------------------------------------------------------------
   --  Recording assembly: window the full columns per Req.

   procedure Assemble
     (Cols   : Column_Vectors.Vector;
      Req    : Types.Read_Request;
      Origin : Long_Float;
      Rec    : in out Types.Recording)
   is
      Duration : Long_Float := 0.0;
      Span_Max : Long_Float := 0.0;
   begin
      for C of Cols loop
         if C.Keep and then C.Rate > 0.0 then
            Duration := Long_Float'Max
              (Duration, Long_Float (C.Data.Length) / C.Rate);
         end if;
      end loop;
      Rec.Duration := Duration;
      Rec.Window_Start := Origin + Req.Start;
      for C of Cols loop
         if C.Keep then
            declare
               Ch    : Types.Channel;
               Load  : Boolean;
               Span  : Long_Float;
               Slice : Types.Sample_Vectors.Vector;
            begin
               Ch.Label := C.Label;
               Ch.Units := C.Units;
               Ch.Sampling_Rate := C.Rate;
               Ch.Samples_In_File := Long_Long_Integer (C.Data.Length);
               Ch.Note := C.Note;
               Ch.Kind := C.Kind;
               Ch.Hidden := C.Hidden;
               Types.Add_Channel (Rec, Ch);
               Types.Decide_Load
                 (Long_Float (C.Data.Length) / C.Rate, C.Rate, Req, Load, Span);
               if Load then
                  declare
                     First : constant Long_Long_Integer :=
                       Types.Start_Index (C.Rate, Req.Start);
                     Count : constant Long_Long_Integer :=
                       Types.Sample_Count
                         (C.Rate, Span, Long_Long_Integer (C.Data.Length), Req.Start);
                  begin
                     for K in 1 .. Count loop
                        Slice.Append (C.Data (Positive (First + K)));
                     end loop;
                     Span_Max := Long_Float'Max (Span_Max, Long_Float (Count) / C.Rate);
                  end;
                  Types.Set_Samples (Rec, Rec.Channels.Last_Index, Slice);
               elsif Ch.Note = "" then
                  declare
                     Item : Types.Channel := Rec.Channels.Last_Element;
                  begin
                     Item.Note := To_Unbounded_String
                       ("not loaded; pass --duration or --full");
                     Rec.Channels.Replace_Element (Rec.Channels.Last_Index, Item);
                  end;
               end if;
            end;
         end if;
      end loop;
      Rec.Window_Duration := Span_Max;
   end Assemble;

   --  ---------------------------------------------------------------
   --  meddb export round-trip

   function Sidecar (Path : String) return String is
   begin
      if Ends_With (Lower (Path), ".csv") then
         return Path (Path'First .. Path'Last - 4) & ".json";
      end if;
      return Path & ".json";
   end Sidecar;

   function Is_Meddb_Export (Json_Path : String) return Boolean is
   begin
      if not Ada.Directories.Exists (Json_Path) then
         return False;
      end if;
      return Ada.Strings.Fixed.Index (Read_Text (Json_Path), """meddb_export_version""") > 0;
   end Is_Meddb_Export;

   procedure Read_Export
     (Csv_Path, Json_Path : String;
      Req                 : Types.Read_Request;
      Rec                 : in out Types.Recording)
   is
      Doc    : Json.Document;
      Lines  : Types.String_Vectors.Vector;
      Header : Types.String_Vectors.Vector;
      Fields : Types.String_Vectors.Vector;
      Cols   : Column_Vectors.Vector;
      Root   : Json.Ref;
      Ref_Hz : Long_Float;
      W0     : Long_Float;
      Rows   : Natural := 0;
   begin
      Json.Parse (Read_Text (Json_Path), Doc);
      Root := Json.Root (Doc);
      Ref_Hz := Json.Number_Or (Doc, Root, "csv_timebase_hz", 0.0);
      W0 := Json.Number_Or (Doc, Json.Member (Doc, Root, "window"), "start_s", 0.0);
      Read_Lines (Csv_Path, Lines);
      if Lines.Is_Empty then
         raise Meddb.Error with "empty export " & Csv_Path;
      end if;
      Split (To_String (Lines.First_Element), Comma, Header);
      if Header.Is_Empty or else To_String (Header.First_Element) /= "time_s" then
         raise Meddb.Error with "meddb export CSV must start with time_s";
      end if;

      Rec.Name := To_Unbounded_String (Json.Text_Or (Doc, Root, "name"));
      Rec.Format_Name := To_Unbounded_String ("meddb-export");
      Rec.Start_Time := To_Unbounded_String (Json.Text_Or (Doc, Root, "start_time"));
      Rec.Comments.Append (To_Unbounded_String
        ("reloaded from a meddb " & Json.Text_Or (Doc, Root, "format") &
         " export of " & Json.Text_Or (Doc, Root, "source")));
      declare
         Cm : constant Json.Ref := Json.Member (Doc, Root, "comments");
      begin
         for I in 1 .. Json.Length (Doc, Cm) loop
            Rec.Comments.Append (To_Unbounded_String
              (Json.Text (Doc, Json.Element (Doc, Cm, I))));
         end loop;
      end;

      --  One Column per JSON channel, in JSON order. CSV columns map by name.
      declare
         Chs : constant Json.Ref := Json.Member (Doc, Root, "channels");
      begin
         for I in 1 .. Json.Length (Doc, Chs) loop
            declare
               Ch : constant Json.Ref := Json.Element (Doc, Chs, I);
               C  : Column;
            begin
               C.Label := To_Unbounded_String (Json.Text_Or (Doc, Ch, "label"));
               C.Units := To_Unbounded_String (Json.Text_Or (Doc, Ch, "units"));
               C.Rate := Json.Number_Or (Doc, Ch, "sampling_rate_hz", Ref_Hz);
               C.Note := To_Unbounded_String (Json.Text_Or (Doc, Ch, "note"));
               C.Kind := To_Unbounded_String (Json.Text_Or (Doc, Ch, "type"));
               C.Hidden := Json.Has (Doc, Ch, "hidden")
                 and then Json.Bool (Doc, Json.Member (Doc, Ch, "hidden"));
               if Json.Has (Doc, Ch, "exported")
                 and then not Json.Bool (Doc, Json.Member (Doc, Ch, "exported"))
               then
                  if C.Note = "" then
                     C.Note := To_Unbounded_String ("not in the export");
                  end if;
               end if;
               Cols.Append (C);
            end;
         end loop;
      end;

      declare
         --  CSV column K+1 -> Cols index (0 when the column is unknown).
         type Map_Array is array (Positive range <>) of Natural;
         Map  : Map_Array (1 .. Natural (Header.Length)) := (others => 0);
         Prev : Map_Array (1 .. Natural (Header.Length)) := (others => Natural'Last);
         Chs  : constant Json.Ref := Json.Member (Doc, Root, "channels");
      begin
         for K in 2 .. Natural (Header.Length) loop
            for I in 1 .. Json.Length (Doc, Chs) loop
               if Json.Text_Or (Doc, Json.Element (Doc, Chs, I), "column") =
                 To_String (Header (K))
               then
                  Map (K) := I;
               end if;
            end loop;
         end loop;
         for L in Lines.First_Index + 1 .. Lines.Last_Index loop
            declare
               Line : constant String := To_String (Lines (L));
            begin
               if Types.Trim (Line) /= "" then
                  Split (Line, Comma, Fields);
                  for K in 2 .. Natural (Header.Length) loop
                     if Map (K) /= 0 then
                        declare
                           C : Column renames Cols (Map (K));
                           J : constant Natural :=
                             (if Ref_Hz > 0.0 and then C.Rate > 0.0
                                and then C.Rate < Ref_Hz * (1.0 - 1.0e-9)
                              then Natural (Long_Float'Floor
                                (Long_Float (Rows) * C.Rate / Ref_Hz))
                              else Rows);
                        begin
                           --  The export leaves a cell empty once a slower
                           --  channel has run out of samples.
                           if J /= Prev (K)
                             and then K <= Natural (Fields.Length)
                             and then Types.Trim (To_String (Fields (K))) /= ""
                           then
                              C.Data.Append (Cell (Fields, K));
                              Prev (K) := J;
                           end if;
                        end;
                     end if;
                  end loop;
                  Rows := Rows + 1;
               end if;
            end;
         end loop;
      end;

      --  Channels not exported stay listed but unloaded.
      declare
         Exported : Column_Vectors.Vector;
         Missing  : Column_Vectors.Vector;
      begin
         for C of Cols loop
            if C.Data.Is_Empty then
               Missing.Append (C);
            else
               Exported.Append (C);
            end if;
         end loop;
         Assemble (Exported, Req, W0, Rec);
         for C of Missing loop
            declare
               Ch : Types.Channel;
            begin
               Ch.Label := C.Label;
               Ch.Units := C.Units;
               Ch.Sampling_Rate := C.Rate;
               Ch.Note := C.Note;
               Ch.Kind := C.Kind;
               Ch.Hidden := C.Hidden;
               Types.Add_Channel (Rec, Ch);
            end;
         end loop;
      end;

      --  Annotations inside the reloaded window.
      declare
         Anns : constant Json.Ref := Json.Member (Doc, Root, "annotations");
         W1   : constant Long_Float := Rec.Window_Start + Rec.Window_Duration;
      begin
         Rec.Annotations_In_File := Json.Length (Doc, Anns);
         for I in 1 .. Json.Length (Doc, Anns) loop
            declare
               A    : constant Json.Ref := Json.Element (Doc, Anns, I);
               Item : Types.Annotation;
            begin
               Item.Onset := Json.Number_Or (Doc, A, "onset_s", 0.0);
               Item.Duration := Json.Number_Or (Doc, A, "duration_s", 0.0);
               Item.Label := To_Unbounded_String (Json.Text_Or (Doc, A, "label"));
               Item.Channel := To_Unbounded_String (Json.Text_Or (Doc, A, "channel"));
               Item.Description := To_Unbounded_String
                 (Json.Text_Or (Doc, A, "description"));
               if Item.Onset + Item.Duration >= Rec.Window_Start
                 and then Item.Onset <= W1
               then
                  Rec.Annotations.Append (Item);
               end if;
            end;
         end loop;
      end;

      --  Representative beat, when the source export carried one.
      if Json.Has (Doc, Root, "representative_beat") then
         declare
            Rb  : constant Json.Ref := Json.Member (Doc, Root, "representative_beat");
            Chs : constant Json.Ref := Json.Member (Doc, Rb, "channels");
            Mk  : constant Json.Ref := Json.Member (Doc, Rb, "annotations");
         begin
            for I in 1 .. Json.Length (Doc, Chs) loop
               declare
                  Ch   : constant Json.Ref := Json.Element (Doc, Chs, I);
                  S    : constant Json.Ref := Json.Member (Doc, Ch, "samples");
                  Item : Types.Channel;
                  Data : Types.Sample_Vectors.Vector;
               begin
                  Item.Label := To_Unbounded_String (Json.Text_Or (Doc, Ch, "label"));
                  Item.Units := To_Unbounded_String (Json.Text_Or (Doc, Ch, "units"));
                  Item.Sampling_Rate := Json.Number_Or (Doc, Ch, "sampling_rate_hz", 0.0);
                  for K in 1 .. Json.Length (Doc, S) loop
                     Data.Append (Json.Number (Doc, Json.Element (Doc, S, K)));
                  end loop;
                  Item.Samples_In_File := Long_Long_Integer (Data.Length);
                  Item.Loaded := True;
                  Rec.Beat_Channels.Append (Item);
                  Rec.Beat_Samples.Append (Data);
               end;
            end loop;
            for I in 1 .. Json.Length (Doc, Mk) loop
               declare
                  A    : constant Json.Ref := Json.Element (Doc, Mk, I);
                  Item : Types.Annotation;
               begin
                  Item.Onset := Json.Number_Or (Doc, A, "onset_s", 0.0);
                  Item.Duration := Json.Number_Or (Doc, A, "duration_s", 0.0);
                  Item.Label := To_Unbounded_String (Json.Text_Or (Doc, A, "label"));
                  Item.Description := To_Unbounded_String
                    (Json.Text_Or (Doc, A, "description"));
                  Rec.Beat_Annotations.Append (Item);
               end;
            end loop;
         end;
      end if;
   end Read_Export;

   --  ---------------------------------------------------------------
   --  OpenSignals

   procedure Bitalino_Convert
     (Sensor : String;
      Raw    : Long_Float;
      Bits   : Positive;
      Value  : out Long_Float;
      Units  : out Unbounded_String;
      Known  : out Boolean)
   is
      VCC  : constant Long_Float := 3.3;
      Frac : constant Long_Float := Raw / (2.0 ** Bits);
      S    : constant String := Ada.Characters.Handling.To_Upper (Sensor);
   begin
      Known := True;
      if S = "ECG" then
         Value := (Frac - 0.5) * VCC / 1100.0 * 1000.0;
         Units := To_Unbounded_String ("mV");
      elsif S = "EMG" then
         Value := (Frac - 0.5) * VCC / 1009.0 * 1000.0;
         Units := To_Unbounded_String ("mV");
      elsif S = "EEG" then
         Value := (Frac - 0.5) * VCC / 41782.0 * 1.0e6;
         Units := To_Unbounded_String ("uV");
      elsif S = "EOG" then
         Value := (Frac - 0.5) * VCC / 2040.0 * 1000.0;
         Units := To_Unbounded_String ("mV");
      elsif S = "EDA" then
         Value := Frac * VCC / 0.132;
         Units := To_Unbounded_String ("uS");
      else
         Known := False;
         Value := Raw;
         Units := To_Unbounded_String ("ADC" & Natural'Image (Bits) & "-bit");
      end if;
   end Bitalino_Convert;

   procedure Read_OpenSignals
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : in out Types.Recording)
   is
      Lines  : Types.String_Vectors.Vector;
      Fields : Types.String_Vectors.Vector;
      Doc    : Json.Document;
      Dev    : Json.Ref;
      Cols   : Column_Vectors.Vector;
      Data_First : Natural := 0;
      Header_Json : Unbounded_String;
   begin
      Read_Lines (Path, Lines);
      for I in Lines.First_Index .. Lines.Last_Index loop
         declare
            L : constant String := Types.Trim (To_String (Lines (I)));
         begin
            if Starts_With (L, "# EndOfHeader") then
               Data_First := I + 1;
               exit;
            elsif Starts_With (L, "# {") then
               Header_Json := To_Unbounded_String (L (L'First + 2 .. L'Last));
            end if;
         end;
      end loop;
      if Data_First = 0 or else Header_Json = "" then
         raise Meddb.Error with "OpenSignals header is missing its JSON line or # EndOfHeader";
      end if;
      Json.Parse (To_String (Header_Json), Doc);
      if Json.Length (Doc, Json.Root (Doc)) < 1 then
         raise Meddb.Error with "OpenSignals header has no device";
      end if;
      Dev := Json.Element (Doc, Json.Root (Doc), 1);
      if Json.Length (Doc, Json.Root (Doc)) > 1 then
         Rec.Comments.Append (To_Unbounded_String
           ("note: OpenSignals file lists" &
            Natural'Image (Json.Length (Doc, Json.Root (Doc))) &
            " devices; only the first (" & Json.Key (Doc, Json.Root (Doc), 1) &
            ") is read"));
      end if;
      declare
         Rate    : constant Long_Float := Json.Number_Or (Doc, Dev, "sampling rate", 0.0);
         Col_List : constant Json.Ref := Json.Member (Doc, Dev, "column");
         Labels  : constant Json.Ref := Json.Member (Doc, Dev, "label");
         Has_Sensor : constant Boolean := Json.Has (Doc, Dev, "sensor");
         Has_Res : constant Boolean := Json.Has (Doc, Dev, "resolution");
         Device  : constant String := Json.Text_Or (Doc, Dev, "device");
         type Index_Array is array (Positive range <>) of Natural;
         Pick    : Index_Array (1 .. Json.Length (Doc, Labels)) := (others => 0);
         Bits    : Index_Array (1 .. Json.Length (Doc, Labels)) := (others => 0);
         Sensors : Types.String_Vectors.Vector;
         Convert : array (1 .. Json.Length (Doc, Labels)) of Boolean := (others => False);
      begin
         if Rate <= 0.0 then
            raise Meddb.Error with "OpenSignals header has no sampling rate";
         end if;
         Rec.Start_Time := To_Unbounded_String
           (Json.Text_Or (Doc, Dev, "date") & "T" & Json.Text_Or (Doc, Dev, "time"));
         Rec.Comments.Append (To_Unbounded_String
           ("device: " & Device & " " & Json.Key (Doc, Json.Root (Doc), 1) &
            " firmware " & Json.Text_Or (Doc, Dev, "firmware version")));
         for I in Pick'Range loop
            declare
               Name : constant String := Json.Text (Doc, Json.Element (Doc, Labels, I));
               C    : Column;
               Sensor : constant String :=
                 (if Has_Sensor
                    and then I <= Json.Length (Doc, Json.Member (Doc, Dev, "sensor"))
                  then Json.Text (Doc, Json.Element (Doc, Json.Member (Doc, Dev, "sensor"), I))
                  else "");
            begin
               for K in 1 .. Json.Length (Doc, Col_List) loop
                  if Json.Text (Doc, Json.Element (Doc, Col_List, K)) = Name then
                     Pick (I) := K;
                  end if;
               end loop;
               if Pick (I) = 0 then
                  raise Meddb.Error with "OpenSignals label " & Name & " is not a column";
               end if;
               if Has_Res
                 and then Pick (I) <= Json.Length (Doc, Json.Member (Doc, Dev, "resolution"))
               then
                  Bits (I) := Natural (Json.Number
                    (Doc, Json.Element (Doc, Json.Member (Doc, Dev, "resolution"), Pick (I))));
               end if;
               Sensors.Append (To_Unbounded_String (Sensor));
               C.Label := To_Unbounded_String (Name);
               C.Rate := Rate;
               if Bits (I) > 0 then
                  declare
                     V : Long_Float;
                     Known : Boolean;
                  begin
                     Bitalino_Convert (Sensor, 0.0, Bits (I), V, C.Units, Known);
                     Convert (I) := Known and then Lower (Device) = "bitalino";
                     if not Convert (I) then
                        C.Units := To_Unbounded_String
                          ("ADC" & Natural'Image (Bits (I)) & "-bit");
                     end if;
                  end;
               end if;
               Rec.Comments.Append (To_Unbounded_String
                 ("channel " & Name & ": sensor " &
                  (if Sensor = "" then "unknown" else Sensor) &
                  (if Bits (I) > 0 then "," & Natural'Image (Bits (I)) & "-bit ADC" else "") &
                  (if Convert (I) then ", converted with the BITalino " &
                     Sensor & " transfer function" else ", raw ADC values")));
               Cols.Append (C);
            end;
         end loop;
         for L in Data_First .. Lines.Last_Index loop
            declare
               Line : constant String := To_String (Lines (L));
            begin
               if Types.Trim (Line) /= "" and then Line (Line'First) /= '#' then
                  Split (Line, Tab, Fields);
                  for I in Pick'Range loop
                     declare
                        Raw : constant Long_Float := Cell (Fields, Pick (I));
                        V   : Long_Float := Raw;
                        U   : Unbounded_String;
                        Known : Boolean;
                     begin
                        if Convert (I) and then Raw = Raw then
                           Bitalino_Convert
                             (To_String (Sensors (I)), Raw, Bits (I), V, U, Known);
                        end if;
                        Cols (I).Data.Append (V);
                     end;
                  end loop;
               end if;
            end;
         end loop;
      end;
      Rec.Format_Name := To_Unbounded_String ("opensignals");
      Assemble (Cols, Req, 0.0, Rec);
   end Read_OpenSignals;

   --  ---------------------------------------------------------------
   --  Generic headered table

   function Is_Time_Name (S : String) return Boolean is
      L : constant String := Lower (Types.Trim (S));
   begin
      return L in "time" | "time_s" | "time (s)" | "time[s]" | "time [s]" | "t"
        | "times" | "seconds" | "sec" | "timestamp" | "time_sec";
   end Is_Time_Name;

   procedure Read_Table
     (Path : String;
      Req  : Types.Read_Request;
      Rate : Long_Float;
      Rec  : in out Types.Recording)
   is
      Lines  : Types.String_Vectors.Vector;
      Fields : Types.String_Vectors.Vector;
      Header : Types.String_Vectors.Vector;
      Cols   : Column_Vectors.Vector;
      Delim  : Delimiter := Comma;
      First  : Natural := 0;
      Has_Header : Boolean := False;
      Time_Col : Natural := 0;
      Fs     : Long_Float := Rate;
      Origin : Long_Float := 0.0;
      Comments_Kept : Natural := 0;
   begin
      Read_Lines (Path, Lines);
      for I in Lines.First_Index .. Lines.Last_Index loop
         declare
            L : constant String := Types.Trim (To_String (Lines (I)));
         begin
            if L = "" then
               null;
            elsif L (L'First) = '#' or else L (L'First) = '%' then
               if Comments_Kept < 20 then
                  Rec.Comments.Append (To_Unbounded_String
                    (Types.Trim (L (L'First + 1 .. L'Last))));
                  Comments_Kept := Comments_Kept + 1;
               end if;
            else
               First := I;
               exit;
            end if;
         end;
      end loop;
      if First = 0 then
         raise Meddb.Error with "no data rows in " & Path;
      end if;
      Delim := Guess (To_String (Lines (First)));
      Split (To_String (Lines (First)), Delim, Fields);
      for F of Fields loop
         if not Is_Number (Types.Trim (To_String (F))) then
            Has_Header := True;
         end if;
      end loop;
      for K in 1 .. Natural (Fields.Length) loop
         declare
            C : Column;
         begin
            if Has_Header then
               Label_Units (To_String (Fields (K)), C.Label, C.Units);
               Header.Append (Fields (K));
            else
               C.Label := To_Unbounded_String ("col" & Types.Trim (Natural'Image (K)));
               Header.Append (C.Label);
            end if;
            if Types.Trim (To_String (C.Label)) = "" then
               C.Label := To_Unbounded_String ("col" & Types.Trim (Natural'Image (K)));
            end if;
            Cols.Append (C);
         end;
      end loop;
      for L in (if Has_Header then First + 1 else First) .. Lines.Last_Index loop
         declare
            Line : constant String := To_String (Lines (L));
         begin
            if Types.Trim (Line) /= ""
              and then Types.Trim (Line) (Types.Trim (Line)'First) not in '#' | '%'
            then
               Split (Line, Delim, Fields);
               for K in 1 .. Natural (Cols.Length) loop
                  Cols (K).Data.Append (Cell (Fields, K));
               end loop;
            end if;
         end;
      end loop;
      --  Drop columns with no numeric cell (ids, text labels).
      for C of Cols loop
         declare
            Any : Boolean := False;
         begin
            for V of C.Data loop
               if V = V then
                  Any := True;
                  exit;
               end if;
            end loop;
            if not Any then
               C.Keep := False;
               Rec.Comments.Append (To_Unbounded_String
                 ("skipped non-numeric column " & To_String (C.Label)));
            end if;
         end;
      end loop;
      if Has_Header and then Is_Time_Name (To_String (Cols (1).Label))
        and then Cols (1).Keep
      then
         Time_Col := 1;
      end if;
      if Fs <= 0.0 then
         if Time_Col /= 0 and then Cols (1).Data.Length >= 2 then
            declare
               T  : Types.Sample_Vectors.Vector renames Cols (1).Data;
               Dt : constant Long_Float :=
                 (T.Last_Element - T.First_Element) / Long_Float (T.Length - 1);
            begin
               if Dt > 0.0 then
                  Fs := 1.0 / Dt;
                  Rec.Comments.Append (To_Unbounded_String
                    ("sampling rate " & Types.Format_Number (Fs) &
                     " Hz from the mean step of time column " &
                     To_String (Cols (1).Label)));
               end if;
            end;
         end if;
         if Fs <= 0.0 then
            raise Meddb.Error with
              "--rate HZ is required for a text table with no meddb JSON sidecar, " &
              "OpenSignals header or time column";
         end if;
      end if;
      if Time_Col /= 0 then
         Origin := Cols (1).Data.First_Element;
         Cols (1).Keep := False;
      end if;
      for C of Cols loop
         C.Rate := Fs;
      end loop;
      Rec.Format_Name := To_Unbounded_String
        (case Delim is
            when Comma => "csv",
            when Tab => "tsv",
            when Semicolon => "csv-semicolon",
            when Space =>
              (if Ends_With (Lower (Path), ".csv") then "csv" else "txt"));
      Assemble (Cols, Req, Origin, Rec);
   end Read_Table;

   --  ---------------------------------------------------------------

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rate : Long_Float;
      Rec  : out Types.Recording)
   is
      Csv_Path : constant String :=
        (if not Ada.Directories.Exists (Path)
           and then Ada.Directories.Exists (Path & ".csv")
         then Path & ".csv" else Path);
   begin
      Rec := (others => <>);
      if not Ada.Directories.Exists (Csv_Path) then
         raise Meddb.Error with "cannot open " & Path;
      end if;
      Rec.Name := To_Unbounded_String (Ada.Directories.Simple_Name (Csv_Path));
      Rec.Source := To_Unbounded_String (Csv_Path);
      declare
         Head : Types.String_Vectors.Vector;
         File : Ada.Text_IO.File_Type;
      begin
         Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Csv_Path);
         if not Ada.Text_IO.End_Of_File (File) then
            Head.Append (To_Unbounded_String (Ada.Text_IO.Get_Line (File)));
         end if;
         Ada.Text_IO.Close (File);
         if not Head.Is_Empty
           and then Starts_With (To_String (Head.First_Element), "# OpenSignals")
         then
            Read_OpenSignals (Csv_Path, Req, Rec);
            return;
         end if;
      end;
      if Is_Meddb_Export (Sidecar (Csv_Path)) then
         Read_Export (Csv_Path, Sidecar (Csv_Path), Req, Rec);
         Rec.Source := To_Unbounded_String (Csv_Path);
         return;
      end if;
      Read_Table (Csv_Path, Req, Rate, Rec);
   end Read;

end Meddb.Csv;
