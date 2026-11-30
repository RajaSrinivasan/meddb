with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  A small, non-validating XML reader for metadata blocks such as XDF stream
--  headers. It keeps elements and their text; attributes, comments,
--  processing instructions and DOCTYPE are skipped; CDATA is kept as text;
--  the five predefined entities and numeric character references are
--  decoded (non-ASCII code points become '?').
package Meddb.Mini_Xml is

   type Document is private;
   type Node is new Natural;
   No_Node : constant Node := 0;

   procedure Parse (Text : String; Doc : out Document);
   --  Raises Meddb.Error on malformed markup.

   function Root (Doc : Document) return Node;
   function Name (Doc : Document; N : Node) return String;
   function Text (Doc : Document; N : Node) return String;
   --  Concatenated direct text content, trimmed.

   function First_Child (Doc : Document; N : Node; Name : String := "") return Node;
   function Next_Sibling (Doc : Document; N : Node; Name : String := "") return Node;
   --  With Name /= "", only elements of that name are returned.

   function Path (Doc : Document; From : Node; Path : String) return Node;
   --  Slash-separated child names, e.g. "desc/channels". No_Node if absent.

   function Path_Text (Doc : Document; From : Node; Path : String;
                       Default : String := "") return String;

private

   use Ada.Strings.Unbounded;

   type Element is record
      Name    : Unbounded_String;
      Text    : Unbounded_String;
      Parent  : Node := No_Node;
      First   : Node := No_Node;
      Last    : Node := No_Node;
      Next    : Node := No_Node;
   end record;

   package Element_Vectors is new Ada.Containers.Vectors (Positive, Element);

   type Document is record
      Items : Element_Vectors.Vector;
   end record;

end Meddb.Mini_Xml;
