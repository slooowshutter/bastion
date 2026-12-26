# Interactive /bin/sh reads ENV after the Mac's login profile. Keep the
# prompt independent of the machine name and workspace UUID in UI tests.
if [ "${TERM_PROGRAM:-}" = Bastion ] && [ "${SHELL:-}" = /bin/sh ]; then
    PS1='$ '
fi
