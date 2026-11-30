with Meddb.Types;

--  XDF (Lab Streaming Layer) reader, pure Ada.
--
--  The chunk layout follows https://github.com/sccn/xdf/wiki/Specifications:
--  magic "XDF:", then chunks of [NumLengthBytes][Length][Tag][Content] with
--  FileHeader (1), StreamHeader (2), Samples (3), ClockOffset (4),
--  Boundary (5) and StreamFooter (6). Stream metadata is XML.
--
--  Time stamps are processed like pyxdf's defaults: missing stamps are
--  deduced from the nominal rate, ClockOffset chunks are fitted per clock
--  segment (clock resets detected as in pyxdf, robust Huber fit) and added
--  to the stamps, and regularly sampled streams are de-jittered with a
--  least-squares line per gap-free segment.
--
--  Mapping to meddb: every regularly sampled numeric stream becomes channels
--  at its nominal rate on one shared time axis that starts at the earliest
--  stamp of any stream (t0). The stream is resampled onto that grid by
--  linear interpolation between neighbouring samples; grid points outside
--  the stream or inside a gap are NaN. String streams become annotations
--  (label = the string), as do irregular numeric streams (label = values).
package Meddb.Xdf is

   type Options is record
      Synchronize_Clocks : Boolean := True;
      Dejitter           : Boolean := True;
   end record;

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording;
      Opts : Options := (others => <>));

end Meddb.Xdf;
