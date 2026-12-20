#!/usr/bin/env bash
log(){ printf '[%s] %s\n' "$1" "$2"; }
log_info(){ log INFO "$*"; }
log_warn(){ log WARN "$*"; }
log_error(){ log ERROR "$*"; }
