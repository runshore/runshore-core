#!/usr/bin/env bash
is_running(){ kill -0 "$1" 2>/dev/null; }
