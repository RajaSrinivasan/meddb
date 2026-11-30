#include "meddb_eeglab_abi.h"

#include <matio.h>

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NAME_CAP 96
#define MAX_FLAT 32

typedef struct {
    char type[NAME_CAP];
    double latency;
    double duration;
} event_t;

struct meddb_eeglab {
    mat_t *file;
    matvar_t *eeg;          /* struct EEG, or NULL for the flat layout */
    matvar_t *data;         /* numeric samples (borrowed from eeg or the flat cache) */
    char setname[256];
    char ref[64];
    char data_file[512];
    int nbchan;
    long long pnts;
    int trials;
    double srate;
    double xmin;
    char (*labels)[NAME_CAP];
    char (*types)[NAME_CAP];
    int nevents;
    event_t *events;
    matvar_t *flat_cache[MAX_FLAT]; /* flat layout: variables read so far */
    int flat_count;
};

static char last_error[512];

const char *meddb_eeglab_last_error(void) {
    return last_error;
}

static void set_error(const char *text) {
    snprintf(last_error, sizeof last_error, "%s", text);
}

/* Field from the EEG struct, or a top-level variable (flat layout). The
   flat variables are read into a small cache owned by the handle. */

static matvar_t *field(meddb_eeglab *set, const char *name) {
    if (set->eeg) {
        return Mat_VarGetStructFieldByName(set->eeg, name, 0);
    }
    for (int i = 0; i < set->flat_count; i++) {
        if (set->flat_cache[i]->name && strcmp(set->flat_cache[i]->name, name) == 0) {
            return set->flat_cache[i];
        }
    }
    if (set->flat_count < MAX_FLAT) {
        matvar_t *v = Mat_VarRead(set->file, name);
        if (v) {
            set->flat_cache[set->flat_count++] = v;
        }
        return v;
    }
    return NULL;
}

static size_t numel(const matvar_t *v) {
    size_t n = 1;
    if (!v) {
        return 0;
    }
    for (int i = 0; i < v->rank; i++) {
        n *= v->dims[i];
    }
    return n;
}

static int is_numeric(const matvar_t *v) {
    if (!v || !v->data) {
        return 0;
    }
    switch (v->class_type) {
    case MAT_C_DOUBLE: case MAT_C_SINGLE:
    case MAT_C_INT8: case MAT_C_UINT8: case MAT_C_INT16: case MAT_C_UINT16:
    case MAT_C_INT32: case MAT_C_UINT32: case MAT_C_INT64: case MAT_C_UINT64:
        return 1;
    default:
        return 0;
    }
}

static double number_at(const matvar_t *v, size_t k) {
    if (!is_numeric(v) || k >= numel(v) || v->isComplex) {
        return NAN;
    }
    switch (v->class_type) {
    case MAT_C_DOUBLE: return ((const double *)v->data)[k];
    case MAT_C_SINGLE: return ((const float *)v->data)[k];
    case MAT_C_INT8: return ((const int8_t *)v->data)[k];
    case MAT_C_UINT8: return ((const uint8_t *)v->data)[k];
    case MAT_C_INT16: return ((const int16_t *)v->data)[k];
    case MAT_C_UINT16: return ((const uint16_t *)v->data)[k];
    case MAT_C_INT32: return ((const int32_t *)v->data)[k];
    case MAT_C_UINT32: return ((const uint32_t *)v->data)[k];
    case MAT_C_INT64: return (double)((const int64_t *)v->data)[k];
    case MAT_C_UINT64: return (double)((const uint64_t *)v->data)[k];
    default: return NAN;
    }
}

static double scalar(meddb_eeglab *set, const char *name, double fallback) {
    matvar_t *v = field(set, name);
    double x = number_at(v, 0);
    return isnan(x) ? fallback : x;
}

/* Text of a char array (UTF-8 bytes or UTF-16 code units, ASCII kept). */
static void text_of(const matvar_t *v, char *dst, size_t cap) {
    size_t n;
    size_t out = 0;
    dst[0] = 0;
    if (!v || v->class_type != MAT_C_CHAR || !v->data || cap == 0) {
        return;
    }
    n = numel(v);
    for (size_t i = 0; i < n && out + 1 < cap; i++) {
        unsigned code;
        if (v->data_type == MAT_T_UINT16 || v->data_type == MAT_T_UTF16) {
            code = ((const uint16_t *)v->data)[i];
        } else if (v->data_type == MAT_T_UINT32 || v->data_type == MAT_T_UTF32) {
            code = ((const uint32_t *)v->data)[i];
        } else {
            code = ((const uint8_t *)v->data)[i];
        }
        if (code == 0) {
            break;
        }
        dst[out++] = code < 128 ? (char)code : '?';
    }
    dst[out] = 0;
    while (out > 0 && dst[out - 1] == ' ') {
        dst[--out] = 0;
    }
}

static void text_field(meddb_eeglab *set, const char *name, char *dst, size_t cap) {
    text_of(field(set, name), dst, cap);
}

/* Struct-array element field: text (char) or number formatted as text. */
static void element_text(matvar_t *array, size_t k, const char *name, char *dst, size_t cap) {
    matvar_t *f = Mat_VarGetStructFieldByName(array, name, k);
    dst[0] = 0;
    if (!f) {
        return;
    }
    if (f->class_type == MAT_C_CHAR) {
        text_of(f, dst, cap);
    } else {
        double x = number_at(f, 0);
        if (!isnan(x)) {
            if (x == floor(x) && fabs(x) < 1e15) {
                snprintf(dst, cap, "%lld", (long long)x);
            } else {
                snprintf(dst, cap, "%g", x);
            }
        }
    }
}

static double element_number(matvar_t *array, size_t k, const char *name) {
    matvar_t *f = Mat_VarGetStructFieldByName(array, name, k);
    if (f && f->class_type == MAT_C_CHAR) {
        char buf[64];
        text_of(f, buf, sizeof buf);
        return buf[0] ? strtod(buf, NULL) : NAN;
    }
    return number_at(f, 0);
}

int meddb_eeglab_open(const char *path, meddb_eeglab **out) {
    meddb_eeglab *set;
    matvar_t *v;
    last_error[0] = 0;
    if (!path || !out) {
        set_error("missing path");
        return -1;
    }
    *out = NULL;
    set = (meddb_eeglab *)calloc(1, sizeof *set);
    if (!set) {
        set_error("out of memory");
        return -1;
    }
    set->file = Mat_Open(path, MAT_ACC_RDONLY);
    if (!set->file) {
        set_error("cannot open EEGLAB .set (matio)");
        free(set);
        return -1;
    }
    set->eeg = Mat_VarRead(set->file, "EEG");
    if (set->eeg && set->eeg->class_type != MAT_C_STRUCT) {
        Mat_VarFree(set->eeg);
        set->eeg = NULL;
    }
    set->nbchan = (int)scalar(set, "nbchan", 0);
    set->pnts = (long long)scalar(set, "pnts", 0);
    set->trials = (int)scalar(set, "trials", 1);
    set->srate = scalar(set, "srate", 0);
    set->xmin = scalar(set, "xmin", 0);
    if (set->trials < 1) {
        set->trials = 1;
    }
    if (set->nbchan <= 0 || set->pnts <= 0 || !(set->srate > 0)) {
        set_error("not an EEGLAB dataset (nbchan / pnts / srate missing)");
        meddb_eeglab_close(set);
        return -1;
    }
    text_field(set, "setname", set->setname, sizeof set->setname);
    text_field(set, "ref", set->ref, sizeof set->ref);

    v = field(set, "data");
    if (v && v->class_type == MAT_C_CHAR) {
        text_of(v, set->data_file, sizeof set->data_file);
    } else if (is_numeric(v) && numel(v) >= (size_t)set->nbchan * (size_t)set->pnts) {
        set->data = v;
    }
    if (!set->data && !set->data_file[0]) {
        text_field(set, "datfile", set->data_file, sizeof set->data_file);
    }
    if (!set->data && !set->data_file[0]) {
        set_error("EEGLAB dataset has neither inline data nor a data file name");
        meddb_eeglab_close(set);
        return -1;
    }

    set->labels = calloc((size_t)set->nbchan, sizeof *set->labels);
    set->types = calloc((size_t)set->nbchan, sizeof *set->types);
    v = field(set, "chanlocs");
    for (int i = 0; i < set->nbchan; i++) {
        if (v && v->class_type == MAT_C_STRUCT && (size_t)i < numel(v)) {
            element_text(v, (size_t)i, "labels", set->labels[i], NAME_CAP);
            element_text(v, (size_t)i, "type", set->types[i], NAME_CAP);
        }
        if (!set->labels[i][0]) {
            snprintf(set->labels[i], NAME_CAP, "Ch%d", i + 1);
        }
    }

    v = field(set, "event");
    if (v && v->class_type == MAT_C_STRUCT && numel(v) > 0) {
        size_t n = numel(v);
        set->events = calloc(n, sizeof *set->events);
        for (size_t k = 0; k < n && set->events; k++) {
            event_t *e = &set->events[set->nevents];
            double lat = element_number(v, k, "latency");
            if (isnan(lat)) {
                continue;
            }
            element_text(v, k, "type", e->type, sizeof e->type);
            e->latency = lat;
            e->duration = element_number(v, k, "duration");
            if (isnan(e->duration)) {
                e->duration = 0;
            }
            set->nevents++;
        }
    }
    *out = set;
    return 0;
}

void meddb_eeglab_close(meddb_eeglab *set) {
    if (!set) {
        return;
    }
    if (set->eeg) {
        Mat_VarFree(set->eeg);
    }
    for (int i = 0; i < set->flat_count; i++) {
        Mat_VarFree(set->flat_cache[i]);
    }
    if (set->file) {
        Mat_Close(set->file);
    }
    free(set->labels);
    free(set->types);
    free(set->events);
    free(set);
}

const char *meddb_eeglab_setname(const meddb_eeglab *set) { return set ? set->setname : ""; }
int meddb_eeglab_nbchan(const meddb_eeglab *set) { return set ? set->nbchan : 0; }
long long meddb_eeglab_pnts(const meddb_eeglab *set) { return set ? set->pnts : 0; }
int meddb_eeglab_trials(const meddb_eeglab *set) { return set ? set->trials : 0; }
double meddb_eeglab_srate(const meddb_eeglab *set) { return set ? set->srate : 0; }
double meddb_eeglab_xmin(const meddb_eeglab *set) { return set ? set->xmin : 0; }
const char *meddb_eeglab_ref(const meddb_eeglab *set) { return set ? set->ref : ""; }
const char *meddb_eeglab_data_file(const meddb_eeglab *set) {
    return set && !set->data ? set->data_file : "";
}
int meddb_eeglab_inline(const meddb_eeglab *set) { return set && set->data ? 1 : 0; }

const char *meddb_eeglab_label(const meddb_eeglab *set, int i) {
    return set && i >= 0 && i < set->nbchan ? set->labels[i] : "";
}
const char *meddb_eeglab_chantype(const meddb_eeglab *set, int i) {
    return set && i >= 0 && i < set->nbchan ? set->types[i] : "";
}
int meddb_eeglab_nevents(const meddb_eeglab *set) { return set ? set->nevents : 0; }
const char *meddb_eeglab_event_type(const meddb_eeglab *set, int i) {
    return set && i >= 0 && i < set->nevents ? set->events[i].type : "";
}
double meddb_eeglab_event_latency(const meddb_eeglab *set, int i) {
    return set && i >= 0 && i < set->nevents ? set->events[i].latency : 0;
}
double meddb_eeglab_event_duration(const meddb_eeglab *set, int i) {
    return set && i >= 0 && i < set->nevents ? set->events[i].duration : 0;
}

int meddb_eeglab_read_inline(const meddb_eeglab *set, int ch, long long start, int count,
                             double *buf) {
    long long total;
    if (!set || !set->data || !buf || ch < 0 || ch >= set->nbchan || start < 0 || count < 0) {
        set_error("invalid inline read");
        return -1;
    }
    total = set->pnts * (long long)set->trials;
    for (int i = 0; i < count; i++) {
        long long t = start + i;
        /* column-major nbchan x pnts x trials: element (ch, t) */
        buf[i] = t < total ? number_at(set->data, (size_t)ch + (size_t)t * (size_t)set->nbchan) : NAN;
    }
    return count;
}
