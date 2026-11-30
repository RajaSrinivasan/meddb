with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.CLI;
with Meddb.Eeglab;
with Meddb.Types;

procedure Meddb_Eeglab is
   use Ada.Strings.Unbounded;
   Opts  : Meddb.CLI.Options;
   Input : Unbounded_String;
   Rec   : Meddb.Types.Recording;
begin
   Meddb.CLI.Parse ("meddb-eeglab", Opts, Input);
   if Opts.Help or else Input = "" then
      Meddb.CLI.Print_Usage ("meddb-eeglab");
      Ada.Text_IO.Put_Line
        ("Reads an EEGLAB .set (matio) with inline data or a sibling .fdt (float32).");
      Ada.Text_IO.Put_Line
        ("Epoched datasets are read with the trials concatenated in time.");
      if not Opts.Help then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
      return;
   end if;
   Meddb.Eeglab.Read (To_String (Input), Meddb.CLI.Request (Opts), Rec);
   Meddb.CLI.Report (Rec, Opts);
exception
   when E : Meddb.Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Meddb_Eeglab;
