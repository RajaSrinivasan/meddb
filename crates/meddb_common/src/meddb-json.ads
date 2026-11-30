with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  Small read-only JSON parser (RFC 8259) for meddb sidecars: meddb export
--  JSON, the OpenSignals header line, and similar metadata. Values live in a
--  Document; a Ref names one node. Parse errors raise Meddb.Error.
package Meddb.Json is

   use Ada.Strings.Unbounded;

   type Kind is (J_Null, J_Bool, J_Number, J_String, J_Array, J_Object);

   type Document is private;
   subtype Ref is Positive;

   procedure Parse (Text : String; Doc : out Document);

   function Root (Doc : Document) return Ref;

   function Kind_Of (Doc : Document; Node : Ref) return Kind;
   function Length (Doc : Document; Node : Ref) return Natural;
   --  Array elements or object members, 1-based.
   function Element (Doc : Document; Node : Ref; Index : Positive) return Ref;
   function Key (Doc : Document; Node : Ref; Index : Positive) return String;

   function Has (Doc : Document; Node : Ref; Name : String) return Boolean;
   --  Raises Meddb.Error when the member is missing.
   function Member (Doc : Document; Node : Ref; Name : String) return Ref;

   function Number (Doc : Document; Node : Ref) return Long_Float;
   --  Strings, numbers and booleans as text ("" for null / containers).
   function Text (Doc : Document; Node : Ref) return String;
   function Bool (Doc : Document; Node : Ref) return Boolean;

   --  Convenience lookups with a default when the member is absent / null.
   function Number_Or
     (Doc : Document; Node : Ref; Name : String; Default : Long_Float)
      return Long_Float;
   function Text_Or
     (Doc : Document; Node : Ref; Name : String; Default : String := "")
      return String;

private

   package Ref_Vectors is new Ada.Containers.Vectors (Positive, Positive);
   package Key_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);

   type Node_Data is record
      K        : Kind := J_Null;
      Num      : Long_Float := 0.0;
      Str      : Unbounded_String;
      Flag     : Boolean := False;
      Children : Ref_Vectors.Vector;
      Keys     : Key_Vectors.Vector;
   end record;

   package Node_Vectors is new Ada.Containers.Vectors (Positive, Node_Data);

   type Document is record
      Nodes : Node_Vectors.Vector;
   end record;

end Meddb.Json;
