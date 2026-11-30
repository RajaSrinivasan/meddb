with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Meddb.CLI;
with Meddb.Csv;
with Meddb.Types;

procedure Meddb_Csv is
   use Ada.Strings.Unbounded;
   Opts  : Meddb.CLI.Options;
   Input : Unbounded_String;
   Rec   : Meddb.Types.Recording;
begin
   Meddb.CLI.Parse ("meddb-csv", Opts, Input);
   if Opts.Help or else Input = "" then
      Meddb.CLI.Print_Usage ("meddb-csv");
      Ada.Text_IO.Put_Line
        ("Reads a meddb export (PREFIX.csv + PREFIX.json), an OpenSignals text file,");
      Ada.Text_IO.Put_Line
        ("or a headered CSV / TSV / whitespace table. A plain table needs --rate HZ");
      Ada.Text_IO.Put_Line
        ("unless its first column is a time column.");
      if not Opts.Help then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
      return;
   end if;
   Meddb.Csv.Read (To_String (Input), Meddb.CLI.Request (Opts), Opts.Rate, Rec);
   Meddb.CLI.Report (Rec, Opts);
exception
   when E : Meddb.Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Meddb_Csv;
