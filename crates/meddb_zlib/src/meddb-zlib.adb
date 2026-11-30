with Ada.Unchecked_Deallocation;
with Interfaces.C;
with Interfaces.C.Strings;
with System;

package body Meddb.Zlib is

   use Ada.Streams;
   use Interfaces.C;

   Z_OK         : constant := 0;
   Z_MEM_ERROR  : constant := -4;
   Z_BUF_ERROR  : constant := -5;
   Z_DATA_ERROR : constant := -3;

   function C_Uncompress
     (Dest : System.Address; Dest_Len : access unsigned_long;
      Src : System.Address; Src_Len : unsigned_long) return int
   with Import, Convention => C, External_Name => "uncompress";

   function C_Version return Interfaces.C.Strings.chars_ptr
   with Import, Convention => C, External_Name => "zlibVersion";

   function C_Gzopen (Path, Mode : Interfaces.C.char_array) return System.Address
   with Import, Convention => C, External_Name => "gzopen";

   function C_Gzread (File : System.Address; Buf : System.Address; Len : unsigned) return int
   with Import, Convention => C, External_Name => "gzread";

   function C_Gzclose (File : System.Address) return int
   with Import, Convention => C, External_Name => "gzclose";

   procedure Dispose is new Ada.Unchecked_Deallocation (Stream_Element_Array, Bytes_Access);

   procedure Free (Item : in out Bytes_Access) is
   begin
      Dispose (Item);
   end Free;

   function Uncompress
     (Source : Stream_Element_Array;
      Size   : Stream_Element_Count) return Bytes_Access
   is
      Result : Bytes_Access := new Stream_Element_Array (1 .. Stream_Element_Offset'Max (Size, 1));
      Len    : aliased unsigned_long := unsigned_long (Size);
      Rc     : int;
   begin
      if Source'Length = 0 then
         Free (Result);
         raise Meddb.Error with "zlib: empty compressed block";
      end if;
      Rc := C_Uncompress (Result.all'Address, Len'Access,
                          Source'Address, unsigned_long (Source'Length));
      if Rc /= Z_OK then
         Free (Result);
         raise Meddb.Error with "zlib: " &
           (case Rc is
               when Z_DATA_ERROR => "corrupt compressed data",
               when Z_BUF_ERROR => "data larger than its declared size",
               when Z_MEM_ERROR => "out of memory",
               when others => "error" & int'Image (Rc));
      end if;
      if Len /= unsigned_long (Size) then
         Free (Result);
         raise Meddb.Error with "zlib: inflated" & unsigned_long'Image (Len) &
           " bytes, expected" & Stream_Element_Count'Image (Size);
      end if;
      return Result;
   end Uncompress;

   function Gunzip_File
     (Path      : String;
      Max_Bytes : Stream_Element_Count) return Bytes_Access
   is
      use type System.Address;
      Gz     : constant System.Address := C_Gzopen (To_C (Path), To_C ("rb"));
      Buf    : Bytes_Access;
      Used   : Stream_Element_Count := 0;
      Rc     : int;
   begin
      if Gz = System.Null_Address then
         raise Meddb.Error with "cannot open " & Path;
      end if;
      Buf := new Stream_Element_Array (1 .. 1_048_576);
      loop
         if Used = Buf'Length then
            if Buf'Length >= Max_Bytes then
               Rc := C_Gzclose (Gz);
               Free (Buf);
               raise Meddb.Error with Path & " decompresses to more than" &
                 Stream_Element_Count'Image (Max_Bytes) & " bytes; gunzip it first";
            end if;
            declare
               Bigger : constant Bytes_Access := new Stream_Element_Array
                 (1 .. Stream_Element_Count'Min (2 * Buf'Length, Max_Bytes));
            begin
               Bigger (1 .. Used) := Buf (1 .. Used);
               Free (Buf);
               Buf := Bigger;
            end;
         end if;
         Rc := C_Gzread (Gz, Buf (Used + 1)'Address,
                         unsigned (Stream_Element_Count'Min (Buf'Length - Used, 2**30)));
         if Rc < 0 then
            Rc := C_Gzclose (Gz);
            Free (Buf);
            raise Meddb.Error with Path & ": corrupt gzip data";
         end if;
         exit when Rc = 0;
         Used := Used + Stream_Element_Count (Rc);
      end loop;
      Rc := C_Gzclose (Gz);
      if Rc /= Z_OK then
         Free (Buf);
         raise Meddb.Error with Path & ": gzip stream is truncated or corrupt";
      end if;
      declare
         Exact : constant Bytes_Access := new Stream_Element_Array (1 .. Stream_Element_Offset'Max (Used, 0));
      begin
         Exact.all := Buf (1 .. Used);
         Free (Buf);
         return Exact;
      end;
   end Gunzip_File;

   function Version return String is
     (Interfaces.C.Strings.Value (C_Version));

end Meddb.Zlib;
