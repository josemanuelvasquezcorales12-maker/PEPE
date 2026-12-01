#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dwg.h>
#include "out_dxf.h"

#ifdef __cplusplus
extern "C" {
#endif

__attribute__((visibility("default"))) __attribute__((used))
int convert_dwg_to_dxf(const char *dwg_path, const char *dxf_path) {
    if (!dwg_path || !dxf_path) return -10;

    Dwg_Data dwg;
    memset(&dwg, 0, sizeof(Dwg_Data));

    int error = dwg_read_file(dwg_path, &dwg);
    if (error >= DWG_ERR_CRITICAL) {
        dwg_free(&dwg);
        return error;
    }

    Bit_Chain dat;
    memset(&dat, 0, sizeof(Bit_Chain));
    dat.fh = fopen(dxf_path, "wb");
    if (!dat.fh) {
        dwg_free(&dwg);
        return -11;
    }

    dat.version = R_2000;
    dat.from_version = dwg.header.from_version;

    error = dwg_write_dxf(&dat, &dwg);
    fclose(dat.fh);
    dwg_free(&dwg);

    return (error >= DWG_ERR_CRITICAL) ? error : 0;
}

#ifdef __cplusplus
}
#endif
