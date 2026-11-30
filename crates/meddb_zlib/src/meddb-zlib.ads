with Ada.Streams;

--  Thin binding to the system zlib (libz) for the readers that need it:
--  zlib streams inside AcqKnowledge files.
package Meddb.Zlib is

   type Bytes_Access is access Ada.Streams.Stream_Element_Array;

   function Uncompress
     (Source : Ada.Streams.Stream_Element_Array;
      Size   : Ada.Streams.Stream_Element_Count) return Bytes_Access;
   --  Inflate a complete zlib stream whose uncompressed size is known.
   --  Raises Meddb.Error if zlib reports an error or the size differs.
   --  The caller frees the result with Free.

   procedure Free (Item : in out Bytes_Access);

   function Version return String;

end Meddb.Zlib;
