with Ada.Streams;

--  Thin binding to the system zlib (libz) for the readers that need it:
--  zlib streams inside AcqKnowledge files and gzip-compressed FIF files.
package Meddb.Zlib is

   type Bytes_Access is access Ada.Streams.Stream_Element_Array;

   function Uncompress
     (Source : Ada.Streams.Stream_Element_Array;
      Size   : Ada.Streams.Stream_Element_Count) return Bytes_Access;
   --  Inflate a complete zlib stream whose uncompressed size is known.
   --  Raises Meddb.Error if zlib reports an error or the size differs.
   --  The caller frees the result with Free.

   function Gunzip_File
     (Path      : String;
      Max_Bytes : Ada.Streams.Stream_Element_Count) return Bytes_Access;
   --  Decompress a whole gzip file into memory (a plain file is returned as
   --  is, as zlib's gzread does). The result is exactly the decompressed
   --  length. Raises Meddb.Error if the file cannot be opened, is corrupt
   --  or truncated, or decompresses to more than Max_Bytes.

   procedure Free (Item : in out Bytes_Access);

   function Version return String;

end Meddb.Zlib;
