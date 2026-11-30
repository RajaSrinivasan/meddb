/* Writes two tiny EEGLAB datasets for the meddb tests (public domain,
   synthetic data):

   tiny_inline.set  MAT v5 file with an EEG struct, inline double data,
                    3 channels x 64 points x 2 trials at 32 Hz, two events
                    (a "square" text type and a numeric type 7).
   tiny_fdt.set     flat layout (top-level variables, as newer EEGLAB writes)
                    pointing at tiny_fdt.fdt: 2 channels x 40 points of
                    little-endian float32 at 20 Hz, one "rt" event.

   Sample value = 100 * channel + point (+ 1000 * trial), channel 1-based.

   cc -O2 make_eeglab.c -I/usr/include/hdf5/serial -lmatio -o make_eeglab
   ./make_eeglab OUTDIR */
#include <matio.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static matvar_t *num(const char *name, double x) {
    size_t d[2] = {1, 1};
    return Mat_VarCreate(name, MAT_C_DOUBLE, MAT_T_DOUBLE, 2, d, &x, 0);
}

static matvar_t *str(const char *name, const char *s) {
    size_t d[2] = {1, strlen(s)};
    return Mat_VarCreate(name, MAT_C_CHAR, MAT_T_UINT8, 2, d, (void *)s, 0);
}

static matvar_t *chanlocs(const char *name, const char **labels, int n) {
    const char *fields[] = {"labels", "type"};
    size_t d[2] = {1, (size_t)n};
    matvar_t *s = Mat_VarCreateStruct(name, 2, d, fields, 2);
    for (int i = 0; i < n; i++) {
        Mat_VarSetStructFieldByName(s, "labels", (size_t)i, str(NULL, labels[i]));
        Mat_VarSetStructFieldByName(s, "type", (size_t)i, str(NULL, "EEG"));
    }
    return s;
}

static void put(mat_t *mat, matvar_t *v) {
    Mat_VarWrite(mat, v, MAT_COMPRESSION_NONE);
    Mat_VarFree(v);
}

int main(int argc, char **argv) {
    char path[1024];
    const char *dir = argc > 1 ? argv[1] : ".";

    /* tiny_inline.set: EEG struct, epoched, inline data. */
    {
        const int nb = 3, pnts = 64, trials = 2;
        double *data = malloc(sizeof(double) * nb * pnts * trials);
        const char *labels[] = {"Cz", "Pz", "Oz"};
        const char *eeg_fields[] = {"setname", "nbchan", "pnts", "trials", "srate", "xmin",
                                    "ref", "data", "chanlocs", "event"};
        const char *ev_fields[] = {"type", "latency", "duration"};
        size_t one[2] = {1, 1};
        size_t dd[3] = {(size_t)nb, (size_t)pnts, (size_t)trials};
        size_t ed[2] = {1, 2};
        matvar_t *eeg, *ev;
        mat_t *mat;
        for (int k = 0; k < trials; k++)
            for (int t = 0; t < pnts; t++)
                for (int c = 0; c < nb; c++)
                    data[c + nb * (t + pnts * k)] = 100.0 * (c + 1) + t + 1000.0 * k;
        eeg = Mat_VarCreateStruct("EEG", 2, one, eeg_fields, 10);
        Mat_VarSetStructFieldByName(eeg, "setname", 0, str(NULL, "tiny epoched"));
        Mat_VarSetStructFieldByName(eeg, "nbchan", 0, num(NULL, nb));
        Mat_VarSetStructFieldByName(eeg, "pnts", 0, num(NULL, pnts));
        Mat_VarSetStructFieldByName(eeg, "trials", 0, num(NULL, trials));
        Mat_VarSetStructFieldByName(eeg, "srate", 0, num(NULL, 32));
        Mat_VarSetStructFieldByName(eeg, "xmin", 0, num(NULL, -0.5));
        Mat_VarSetStructFieldByName(eeg, "ref", 0, str(NULL, "average"));
        Mat_VarSetStructFieldByName(eeg, "data", 0,
            Mat_VarCreate(NULL, MAT_C_DOUBLE, MAT_T_DOUBLE, 3, dd, data, 0));
        Mat_VarSetStructFieldByName(eeg, "chanlocs", 0, chanlocs(NULL, labels, nb));
        ev = Mat_VarCreateStruct(NULL, 2, ed, ev_fields, 3);
        Mat_VarSetStructFieldByName(ev, "type", 0, str(NULL, "square"));
        Mat_VarSetStructFieldByName(ev, "latency", 0, num(NULL, 11));
        Mat_VarSetStructFieldByName(ev, "duration", 0, num(NULL, 0));
        Mat_VarSetStructFieldByName(ev, "type", 1, num(NULL, 7));
        Mat_VarSetStructFieldByName(ev, "latency", 1, num(NULL, 81));
        Mat_VarSetStructFieldByName(ev, "duration", 1, num(NULL, 4));
        Mat_VarSetStructFieldByName(eeg, "event", 0, ev);
        snprintf(path, sizeof path, "%s/tiny_inline.set", dir);
        mat = Mat_CreateVer(path, NULL, MAT_FT_MAT5);
        if (!mat) { perror(path); return 1; }
        put(mat, eeg);
        Mat_Close(mat);
        free(data);
    }

    /* tiny_fdt.set + tiny_fdt.fdt: flat layout, continuous, float32 file. */
    {
        const int nb = 2, pnts = 40;
        const char *labels[] = {"C3", "C4"};
        const char *ev_fields[] = {"type", "latency", "duration"};
        size_t ed[2] = {1, 1};
        matvar_t *ev;
        mat_t *mat;
        FILE *f;
        snprintf(path, sizeof path, "%s/tiny_fdt.fdt", dir);
        f = fopen(path, "wb");
        if (!f) { perror(path); return 1; }
        for (int t = 0; t < pnts; t++)
            for (int c = 0; c < nb; c++) {
                float x = (float)(100.0 * (c + 1) + t) + 0.25f;
                uint32_t w;
                unsigned char b[4];
                memcpy(&w, &x, 4);
                b[0] = w & 0xff; b[1] = (w >> 8) & 0xff; b[2] = (w >> 16) & 0xff; b[3] = w >> 24;
                fwrite(b, 1, 4, f);
            }
        fclose(f);
        snprintf(path, sizeof path, "%s/tiny_fdt.set", dir);
        mat = Mat_CreateVer(path, NULL, MAT_FT_MAT5);
        if (!mat) { perror(path); return 1; }
        put(mat, str("setname", "tiny continuous"));
        put(mat, num("nbchan", nb));
        put(mat, num("pnts", pnts));
        put(mat, num("trials", 1));
        put(mat, num("srate", 20));
        put(mat, num("xmin", 0));
        put(mat, str("ref", "common"));
        put(mat, str("data", "tiny_fdt.fdt"));
        put(mat, str("datfile", "tiny_fdt.fdt"));
        put(mat, chanlocs("chanlocs", labels, nb));
        ev = Mat_VarCreateStruct("event", 2, ed, ev_fields, 3);
        Mat_VarSetStructFieldByName(ev, "type", 0, str(NULL, "rt"));
        Mat_VarSetStructFieldByName(ev, "latency", 0, num(NULL, 21));
        Mat_VarSetStructFieldByName(ev, "duration", 0, num(NULL, 0));
        put(mat, ev);
        Mat_Close(mat);
    }
    return 0;
}
