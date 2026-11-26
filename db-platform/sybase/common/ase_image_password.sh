#!/usr/bin/env bash
###############################################################################
# ase_image_password.sh  (dbplat-ase-image-password)
#
# dbplat_ase_image_password prints the sa password the Sybase image was built
# with: SY_CFG_ASE_PASSWORD in db-platform/sybase/image/response-file.txt (the
# SAP installer answers that image/build.sh uses). It is the one place the
# password is kept, so scripts do not carry their own copy. Callers keep it in
# a variable, pass it on stdin or in the environment, and never print it.
#
# Usage:  source db-platform/sybase/common/ase_image_password.sh
#         SYBASE_PASSWORD="${SYBASE_PASSWORD:-$(dbplat_ase_image_password)}"
###############################################################################

dbplat_ase_image_password()
{
    local response_file
    response_file="${DBPLAT_ASE_RESPONSE_FILE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../image" && pwd)/response-file.txt}"
    [[ -r "${response_file}" ]] || return 1
    sed -n 's/^SY_CFG_ASE_PASSWORD=//p' "${response_file}" | tail -1 | tr -d '\r'
}
