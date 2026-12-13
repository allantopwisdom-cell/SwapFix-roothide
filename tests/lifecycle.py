"""Run maintainer scripts against a private mock PATH; never contact launchd."""
import pathlib, subprocess, os, tempfile
with tempfile.TemporaryDirectory() as root:
    d=pathlib.Path(root)
    target=d/'Library/LaunchDaemons/com.swapfix.rh071d.plist'
    target.parent.mkdir(parents=True)
    target.touch()
    for name,body in {
        'jbroot':'echo "$TMPROOT$1"',
        'launchctl':'''case "$1" in
        print) test "$2" = system/com.swapfix.rh071d && test -f "$TMPROOT/running" ;;
        bootstrap) test "$2" = system && test -f "$3" && test -z "$REJECT" && : > "$TMPROOT/running" ;;
        bootout) test "$2" = system/com.swapfix.rh071d && /bin/rm "$TMPROOT/running" ;;
        *) exit 99 ;;
        esac'''
    }.items():
        f=d/name
        f.write_text('#!/bin/sh\n'+body+'\n')
        f.chmod(0o755)
    for name in ['postinst','postinst','prerm','prerm','reject']:
        res=subprocess.run(['/bin/sh','layout/DEBIAN/'+('postinst' if name=='reject' else name)],
            env={'PATH':root,'TMPROOT':root,'REJECT':'1' if name=='reject' else ''},timeout=5)
        assert (res.returncode==0)==(name!='reject')
        assert (d/'running').exists()==(name=='postinst')
print('maintainer script simulation passed')
