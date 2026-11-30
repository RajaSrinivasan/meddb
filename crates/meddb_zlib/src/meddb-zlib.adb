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

   function Version return String is
     (Interfaces.C.Strings.Value (C_Version));

end Meddb.Zlib;
