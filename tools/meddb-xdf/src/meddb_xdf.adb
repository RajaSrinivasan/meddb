with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.CLI;
with Meddb.Types;
with Meddb.Xdf;

procedure Meddb_Xdf is
   use Ada.Strings.Unbounded;
   Opts  : Meddb.CLI.Options;
   Input : Unbounded_String;
   Rec   : Meddb.Types.Recording;
begin
   Meddb.CLI.Parse ("meddb-xdf", Opts, Input);
   if Opts.Help or else Input = "" then
      Meddb.CLI.Print_Usage ("meddb-xdf");
      Ada.Text_IO.Put_Line
        ("Reads an XDF (Lab Streaming Layer) file. Numeric streams share one time axis");
      Ada.Text_IO.Put_Line
        ("(clock offsets applied, resampled to their nominal rates); string streams are");
      Ada.Text_IO.Put_Line ("printed as annotations. --list-only prints the streams.");
      if not Opts.Help then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
      return;
   end if;
   Meddb.Xdf.Read (To_String (Input), Meddb.CLI.Request (Opts), Rec);
   Meddb.CLI.Report (Rec, Opts);
exception
   when E : Meddb.Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Meddb_Xdf;
