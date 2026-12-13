#define SF_HOST_TEST 1
#import "../Common.h"
#include <assert.h>
int main(void) {
    @autoreleasepool {
        NSDictionary *d=@{@"enabled":@YES,@"protect_bids":@[@"org.example.one"]};
        assert([SFConfig(d) isEqual:d]);
        assert(!SFConfig(nil));
        assert(!SFConfig(@42));
        for (id ids in @[@[@1],@[@"com.apple.mobilephone"],@[@"x.x",@"x.x"],@[@"x.y",@"a.b",@"b.c",@"c.d"],@[@"a/b.c"],@"oops"])
            assert(!SFConfig((@{@"enabled":@YES,@"protect_bids":ids})));
        assert(!SFConfig((@{@"enabled":@1,@"protect_bids":@[]})));
        NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        assert(SFWrite(file,d,0600));
        assert([SFRead(file,getuid()) isEqual:d]);
        assert(!SFRead(file,getuid()+1));
        chmod(file.fileSystemRepresentation,0666);
        assert(!SFRead(file,getuid()));
        unlink(file.fileSystemRepresentation);
        assert(!SFRead(file,getuid()));
        // RH1 boxed a C expression instead of a Boolean. Exercise the exact old code.
        NSArray *ids=d[@"protect_bids"];
        for (NSNumber *v in @[@NO,@YES]) {
            BOOL enabled=v.boolValue;
            NSDictionary *old=@{@"protect_bids":ids,@"enabled":@(enabled && ids.count>0)};
            assert(SFConfig(old)==nil);
            NSDictionary *newConfig=SFPanelConfig(ids,enabled);
            assert(newConfig && [newConfig[@"enabled"] boolValue]==enabled);
        }
        puts("RH1 rejection reproduced for both switch states");
        NSString *reason=nil;
        uid_t owner=geteuid();
        NSString *backup=[file stringByAppendingString:@".backup"];
        assert(SFSaveSelection(file,owner,ids,NO,&reason) && !reason);
        NSDictionary *single=SFConfig(SFRead(file,owner));
        assert(single && [single[@"protect_bids"] isEqual:ids] && ![single[@"enabled"] boolValue]);
        assert(SFSaveSelection(file,owner,ids,YES,&reason));
        assert([SFConfig(SFRead(file,owner)) isEqual:d]);
        assert(SFSaveSelection(backup,owner,ids,NO,&reason));
        assert(SFSaveSelection(file,owner,@[],YES,&reason));
        NSDictionary *empty=SFConfig(SFRead(file,owner));
        assert(empty && ![empty[@"enabled"] boolValue] && ![empty[@"protect_bids"] count]);
        assert(SFSaveSelection(file,owner,SFConfig(SFRead(backup,owner))[@"protect_bids"],NO,&reason));
        assert([SFConfig(SFRead(file,owner)) isEqual:single]);
        assert(!SFSaveSelection(file,owner,@[@"com.apple.mobilesafari"],YES,&reason) && reason.length);
        assert(!SFSaveSelection(file,owner+1,ids,YES,&reason) && reason.length);
        assert([SFConfig(SFRead(file,owner)) isEqual:single]);
        assert(!SFSaveSelection([file stringByAppendingPathComponent:@"bad"],owner,ids,NO,&reason));
        assert([reason containsString:@"errno"]);
        unlink(file.fileSystemRepresentation);
        NSString *undo=[backup stringByAppendingString:@".undo"];
        assert(SFReadBackup(backup,owner)); // legacy format
        assert(SFUpdateList(file,undo,owner,ids,NO,&reason));
        NSString *first=SFRevision(SFRead(file,owner));
        assert(first.length);
        assert(SFUpdateList(file,undo,owner,ids,NO,&reason));
        assert([first isEqual:SFRevision(SFRead(file,owner))]);
        assert(SFBackup(backup,owner,ids,&reason));
        assert(SFReadBackup(backup,owner)[@"savedAt"]);
        NSArray *newList=@[@"org.example.b",@"org.example.a"];
        assert(SFUpdateList(file,undo,owner,newList,YES,&reason));
        assert([SFReadBackup(undo,owner)[@"protect_bids"] isEqual:ids]);
        assert(![first isEqual:SFRevision(SFRead(file,owner))]);
        assert(SFUpdateList(file,undo,owner,SFReadBackup(backup,owner)[@"protect_bids"],NO,&reason));
        assert(![SFRead(file,owner)[@"enabled"] boolValue]);
        assert([SFReadBackup(undo,owner)[@"protect_bids"] isEqual:newList]);
        assert(SFWrite(backup,d,0600) && !SFReadBackup(backup,owner));
        assert(SFWrite(backup,(@{@"enabled":@NO,@"backupVersion":@99,@"protect_bids":ids}),0600));
        assert(!SFReadBackup(backup,owner));
        assert(!SFReadBackup(undo,owner+1));
        unlink(undo.fileSystemRepresentation);
        unlink(file.fileSystemRepresentation);
        unlink(backup.fileSystemRepresentation);
        puts("RH10 backup, previous list, disabled restore, stale version and unchanged write checks passed");
        puts("RH2 selection, toggle, clear, backup, restore and error cases passed");
        puts("configuration tests passed");
    }
}
