#ifndef MEDDB_AECG_ANN_H
#define MEDDB_AECG_ANN_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct meddb_aecg_notes meddb_aecg_notes;

int meddb_aecg_notes_load(const char *path, meddb_aecg_notes **out);
void meddb_aecg_notes_free(meddb_aecg_notes *notes);
const char *meddb_aecg_notes_last_error(void);

int meddb_aecg_notes_count(const meddb_aecg_notes *notes);
int meddb_aecg_notes_overlay(const meddb_aecg_notes *notes, int index);
double meddb_aecg_notes_onset(const meddb_aecg_notes *notes, int index);
double meddb_aecg_notes_duration(const meddb_aecg_notes *notes, int index);
const char *meddb_aecg_notes_label(const meddb_aecg_notes *notes, int index);
const char *meddb_aecg_notes_description(const meddb_aecg_notes *notes, int index);
const char *meddb_aecg_notes_channel(const meddb_aecg_notes *notes, int index);

/* Representative beat waveforms from the first REPRESENTATIVE_BEAT
   derivedSeries. Load succeeds with zero leads when the file has none. */
typedef struct meddb_aecg_beat meddb_aecg_beat;

int meddb_aecg_beat_load(const char *path, meddb_aecg_beat **out);
void meddb_aecg_beat_free(meddb_aecg_beat *beat);
int meddb_aecg_beat_nleads(const meddb_aecg_beat *beat);
double meddb_aecg_beat_rate(const meddb_aecg_beat *beat);
const char *meddb_aecg_beat_label(const meddb_aecg_beat *beat, int index);
const char *meddb_aecg_beat_units(const meddb_aecg_beat *beat, int index);
int meddb_aecg_beat_nsamples(const meddb_aecg_beat *beat, int index);
double meddb_aecg_beat_value(const meddb_aecg_beat *beat, int index, int sample);

#ifdef __cplusplus
}
#endif

#endif
