with Meddb.Types;

--  BIOPAC AcqKnowledge (.acq) reader, pure Ada except zlib for compressed
--  files. There is no public specification; the header layouts follow the
--  bioread project's reverse-engineered notes and tables
--  (https://github.com/uwmadison-chm/bioread, MIT). Supported: file
--  revisions 30 (AcqKnowledge 2.0) through 5.x, little- and big-endian
--  (old Mac) files, uncompressed interleaved data and zlib-compressed
--  per-channel data, per-channel sample-rate dividers, and event markers.
--
--  libbiosig 3.9.0 was tried first (#12): it rejects every bioread test file
--  ("invalid channel type" for 3.8.1, "format not supported" for 4.x/5.x).
package Meddb.Acq is

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording);

end Meddb.Acq;
