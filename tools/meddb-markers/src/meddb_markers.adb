with Ada.Command_Line;
with Ada.Containers;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Medalg;
with Meddb;
with Meddb.Csv;
with Meddb.Types;

--  meddb-markers reads one channel of a meddb CSV+JSON export and, when
--  medalg exposes a detector, writes the marker JSON documented in
--  julia/overlays/README.md (schema owned by medalg plots/README.md).
--
--  The pinned medalg checkout (scripts/fetch_medalg.sh) is the skeleton:
--  Medalg.Tree_Version is the only callable subprogram. Medalg.Common,
--  Medalg.ECG, and Medalg.Hemodynamics.ABP are empty specs.
--
--  TODO(medalg Phase A): call the fs gate in Medalg.Common before any
--  detector. Refuse, degrade, or return not-available. A dicrotic notch
--  the gate does not return must not be written into "markers"; put the
--  reason in "notes" (CHARIS 50 Hz, or a low-confidence 125 Hz beat).
--
--  TODO(medalg Phase B): call Medalg.ECG for --detector r_peaks and
--  Medalg.Hemodynamics.ABP for --detector abp, passing the channel's
--  samples and sampling_rate_hz. Write onset / systolic / diastolic /
--  r_peak from what the detector returned. Do not invent detections.
procedure Meddb_Markers is
   use Ada.Strings.Unbounded;

   type Detector_Name is (R_Peaks, ABP);

   procedure Usage is
   begin
      Ada.Text_IO.Put_Line ("meddb-markers --version");
      Ada.Text_IO.Put_Line ("meddb-markers --help");
      Ada.Text_IO.Put_Line
        ("meddb-markers EXPORT_PREFIX --channel NAME --detector r_peaks|abp [--output FILE]");
      Ada.Text_IO.Put_Line
        ("EXPORT_PREFIX is the meddb --export prefix (PREFIX.csv and PREFIX.json).");
      Ada.Text_IO.Put_Line
        ("This pin of medalg has no detector bodies, so no marker file is written.");
   end Usage;

   function To_Detector (Text : String) return Detector_Name is
   begin
      if Text = "r_peaks" then
         return R_Peaks;
      elsif Text = "abp" then
         return ABP;
      else
         raise Meddb.Error with
           "unknown detector " & Text & " (expected r_peaks or abp)";
      end if;
   end To_Detector;

   function Detector_Text (Which : Detector_Name) return String is
   begin
      case Which is
         when R_Peaks =>
            return "r_peaks";
         when ABP =>
            return "abp";
      end case;
   end Detector_Text;

   Prefix   : Unbounded_String;
   Channel  : Unbounded_String;
   Output   : Unbounded_String;
   Detector : Detector_Name := R_Peaks;
   Have_Det : Boolean := False;
   Version  : Boolean := False;
   Help     : Boolean := False;

   procedure Parse is
      use Ada.Command_Line;
      I : Positive := 1;
   begin
      while I <= Argument_Count loop
         declare
            A : constant String := Argument (I);
         begin
            if A in "--help" | "-h" then
               Help := True;
            elsif A = "--version" then
               Version := True;
            elsif A in "--channel" | "--detector" | "--output" then
               if I = Argument_Count then
                  raise Meddb.Error with A & " needs a value";
               end if;
               if A = "--channel" then
                  Channel := To_Unbounded_String (Argument (I + 1));
               elsif A = "--detector" then
                  Detector := To_Detector (Argument (I + 1));
                  Have_Det := True;
               else
                  Output := To_Unbounded_String (Argument (I + 1));
               end if;
               I := I + 1;
            elsif A'Length > 0 and then A (A'First) = '-' then
               raise Meddb.Error with "unknown argument " & A;
            elsif Prefix /= "" then
               raise Meddb.Error with "unexpected argument " & A;
            else
               Prefix := To_Unbounded_String (A);
            end if;
         end;
         I := I + 1;
      end loop;
   end Parse;

   procedure Run_Stub is
      Req : constant Meddb.Types.Read_Request := (Start => 0.0, Duration => -1.0, Full => True);
      Rec : Meddb.Types.Recording;
      Idx : Natural := 0;
   begin
      Meddb.Csv.Read (To_String (Prefix), Req, 0.0, Rec);
      for I in Rec.Channels.First_Index .. Rec.Channels.Last_Index loop
         if To_String (Rec.Channels (I).Label) = To_String (Channel) then
            Idx := I;
            exit;
         end if;
      end loop;
      if Idx = 0 then
         raise Meddb.Error with "channel not in export: " & To_String (Channel);
      end if;
      Ada.Text_IO.Put_Line ("medalg " & Medalg.Tree_Version);
      Ada.Text_IO.Put_Line ("channel: " & To_String (Channel));
      Ada.Text_IO.Put_Line
        ("sampling_rate_hz: " &
         Meddb.Types.Trim (Long_Float'Image (Rec.Channels (Idx).Sampling_Rate)));
      Ada.Text_IO.Put_Line
        ("samples: " &
         Meddb.Types.Trim (Ada.Containers.Count_Type'Image (Rec.Samples (Idx).Length)));
      Ada.Text_IO.Put_Line ("detector: " & Detector_Text (Detector));
      --  Phase A and Phase B entry points do not exist on this pin, so the
      --  statements below are the whole detector call. They must stay a
      --  refusal: writing r_peak / onset / systolic / diastolic / dicrotic
      --  here would invent markers medalg did not return.
      Ada.Text_IO.Put_Line
        ("TODO(medalg Phase A): Medalg.Common is an empty package on this pin; " &
         "the fs gate (refuse / degrade / not-available) is not callable yet.");
      Ada.Text_IO.Put_Line
        ("TODO(medalg Phase B): Medalg.ECG and Medalg.Hemodynamics.ABP have no " &
         "detector subprograms on this pin. Not inventing r_peak, onset, " &
         "systolic, diastolic, or dicrotic markers.");
      if Output /= "" then
         Ada.Text_IO.Put_Line ("output: " & To_String (Output) & " (not created)");
      end if;
      Ada.Text_IO.Put_Line ("markers: not-written");
   end Run_Stub;

begin
   Parse;
   if Help then
      Usage;
      return;
   end if;
   if Version then
      Ada.Text_IO.Put_Line ("meddb-markers");
      Ada.Text_IO.Put_Line ("medalg " & Medalg.Tree_Version);
      Ada.Text_IO.Put_Line
        ("pin: skeleton (Medalg.Common and detectors are empty specs)");
      return;
   end if;
   if Prefix = "" or else Channel = "" or else not Have_Det then
      Usage;
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   Run_Stub;
exception
   when E : Meddb.Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Meddb_Markers;
