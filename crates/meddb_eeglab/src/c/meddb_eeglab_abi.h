#ifndef MEDDB_EEGLAB_ABI_H
#define MEDDB_EEGLAB_ABI_H

/* EEGLAB .set metadata via matio. Handles a saved EEG struct (variable
   "EEG") and the flat layout (one variable per field). Samples stored in
   the .set are served by meddb_eeglab_read_inline; an external .fdt is
   read by the Ada side. */

#ifdef __cplusplus
extern "C" {
#endif

typedef struct meddb_eeglab meddb_eeglab;

int meddb_eeglab_open(const char *path, meddb_eeglab **out);
void meddb_eeglab_close(meddb_eeglab *set);
const char *meddb_eeglab_last_error(void);

const char *meddb_eeglab_setname(const meddb_eeglab *set);
int meddb_eeglab_nbchan(const meddb_eeglab *set);
long long meddb_eeglab_pnts(const meddb_eeglab *set);
int meddb_eeglab_trials(const meddb_eeglab *set);
double meddb_eeglab_srate(const meddb_eeglab *set);
double meddb_eeglab_xmin(const meddb_eeglab *set);
const char *meddb_eeglab_ref(const meddb_eeglab *set);
/* "" when the samples are inside the .set; else the .fdt / .dat name as
   stored (no directory). */
const char *meddb_eeglab_data_file(const meddb_eeglab *set);
/* 1 when the .set holds the samples (EEG.data is numeric). */
int meddb_eeglab_inline(const meddb_eeglab *set);

const char *meddb_eeglab_label(const meddb_eeglab *set, int index);
const char *meddb_eeglab_chantype(const meddb_eeglab *set, int index);

int meddb_eeglab_nevents(const meddb_eeglab *set);
const char *meddb_eeglab_event_type(const meddb_eeglab *set, int index);
double meddb_eeglab_event_latency(const meddb_eeglab *set, int index);
double meddb_eeglab_event_duration(const meddb_eeglab *set, int index);

/* Copy count samples of channel ch starting at concatenated point start
   (0-based) from inline data into buf. Returns count or -1. */
int meddb_eeglab_read_inline(const meddb_eeglab *set, int ch, long long start, int count,
                             double *buf);

#ifdef __cplusplus
}
#endif

#endif
