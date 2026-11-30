with Meddb.Types;

--  EEGLAB datasets: a .set (MATLAB v5/v7 struct, read with matio) and either
--  inline samples or a sibling .fdt of little-endian float32, channels by
--  points (by trials). Epoched sets (trials > 1) are read as the trials
--  concatenated in time, with an "epoch N" annotation at each boundary.
--  MATLAB v7.3 (HDF5) .set files are not supported by matio's reader here
--  and are rejected with a clear error.
package Meddb.Eeglab is

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording);

end Meddb.Eeglab;
