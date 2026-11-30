with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.CLI;
with Meddb.Types;
with Meddb.Fif;

procedure Meddb_Fif is
   use Ada.Strings.Unbounded;
   Opts  : Meddb.CLI.Options;
   Input : Unbounded_String;
   Rec   : Meddb.Types.Recording;
begin
   Meddb.CLI.Parse ("meddb-fif", Opts, Input);
   if Opts.Help or else Input = "" then
      Meddb.CLI.Print_Usage ("meddb-fif");
      Ada.Text_IO.Put_Line
        ("Reads a FIF (Neuromag / MNE) continuous raw file, .fif or .fif.gz, and the");
      Ada.Text_IO.Put_Line
        ("other parts of a split recording. Values are in uV, fT and fT/cm; MNE");
      Ada.Text_IO.Put_Line
        ("annotations and stim-channel events are printed as annotations.");
      if not Opts.Help then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
      return;
   end if;
   Meddb.Fif.Read (To_String (Input), Meddb.CLI.Request (Opts), Rec);
   Meddb.CLI.Report (Rec, Opts);
exception
   when E : Meddb.Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Meddb_Fif;
