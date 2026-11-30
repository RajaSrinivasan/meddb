with Ada.Strings.Unbounded;

with Meddb.Types;

--  Text-table waveforms, pure Ada:
--
--  * a meddb export (PREFIX.csv plus PREFIX.json from any meddb-* --export):
--    rates, units, annotations and the representative beat come from the
--    JSON, and channels slower than the CSV timebase are read back at their
--    native rate (the export's sample-and-hold is undone);
--  * OpenSignals (BITalino) text: "# OpenSignals Text File Format", a JSON
--    header line, "# EndOfHeader", then tab-separated columns;
--  * a plain headered CSV, TSV, semicolon or whitespace table. The sampling
--    rate comes from Rate (--rate) or, failing that, a leading time column.
package Meddb.Csv is

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rate : Long_Float;
      Rec  : out Types.Recording);

   --  BITalino transfer functions (sensor name, ADC value, resolution in
   --  bits). Returns False when the sensor has no known conversion.
   procedure Bitalino_Convert
     (Sensor : String;
      Raw    : Long_Float;
      Bits   : Positive;
      Value  : out Long_Float;
      Units  : out Ada.Strings.Unbounded.Unbounded_String;
      Known  : out Boolean);

end Meddb.Csv;
