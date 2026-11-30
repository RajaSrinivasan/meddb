with Meddb.Types;

--  FIF (Neuromag / MNE) continuous raw reader. Pure Ada except zlib for
--  .fif.gz. Walks the FIFF tag chain (16-byte big-endian tag headers:
--  kind, type, size, next) and its block structure, after the FIFF
--  specification as implemented by MNE-Python (mne/_fiff, BSD-3-Clause).
--
--  Supported: raw / continuous / IAS raw data blocks; data buffers stored
--  as short, int, float, double or dau_pack16; FIFF_DATA_SKIP and
--  FIFF_FIRST_SAMPLE handled as MNE does (skipped buffers become NaN and a
--  BAD_ACQ_SKIP annotation); channel info with the extended FIFFB_CH_INFO
--  names; bad channels; MNE annotations; events found on the stim channel
--  with mne.find_events' defaults; files split by MNE (FIFFB_REF
--  next-file blocks). Values are calibrated as raw * cal * range (SI) and
--  shown in display units: V as uV, T as fT, T/m as fT/cm.
--
--  Evoked, epochs, forward, inverse and covariance files are out of scope
--  and are rejected with a message. SSP projectors are not applied (as
--  mne.io.read_raw_fif by default).
package Meddb.Fif is

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording);

end Meddb.Fif;
