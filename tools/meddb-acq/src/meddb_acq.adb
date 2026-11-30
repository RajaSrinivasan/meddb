with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.CLI;
with Meddb.Types;
with Meddb.Acq;

procedure Meddb_Acq is
   use Ada.Strings.Unbounded;
   Opts  : Meddb.CLI.Options;
   Input : Unbounded_String;
   Rec   : Meddb.Types.Recording;
begin
   Meddb.CLI.Parse ("meddb-acq", Opts, Input);
   if Opts.Help or else Input = "" then
      Meddb.CLI.Print_Usage ("meddb-acq");
      Ada.Text_IO.Put_Line
        ("Reads a BIOPAC AcqKnowledge (.acq) file, AcqKnowledge 2.x to 5.x, compressed");
      Ada.Text_IO.Put_Line
        ("or not. Channels keep their own rates (base rate / divider); event markers");
      Ada.Text_IO.Put_Line ("are printed as annotations.");
      if not Opts.Help then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
      return;
   end if;
   Meddb.Acq.Read (To_String (Input), Meddb.CLI.Request (Opts), Rec);
   Meddb.CLI.Report (Rec, Opts);
exception
   when E : Meddb.Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Meddb_Acq;
