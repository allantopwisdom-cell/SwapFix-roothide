# RC3 regression isolation

RC2 payload inspected locally: version 1.1.4~rc2, new switch selectors are present. Device still reports same failure, so do not assume old cache is the only cause. RC3 uses a distinct bundle executable, class names and visible entry label, a new default-off preference key, a versioned non-address status summary and package consistency checks. No kernel policy changes. New bundle path is conventional RootHide scheme, not the original explicit /var/jb archive path. CI verifies structure, not UI execution. Device evidence still required.
