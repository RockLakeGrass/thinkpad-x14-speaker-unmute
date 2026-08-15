#!/bin/bash
# Convenience wrapper. The removal logic lives in install.sh so that a
# standalone, downloaded installer can also uninstall itself.
exec bash "$(dirname "$0")/install.sh" --uninstall "$@"
