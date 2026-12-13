#define SF_HOST_TEST 1
#import "../Inspect.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        uid_t owner=geteuid();
        NSString *source=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *other=[source stringByAppendingString:@".other"];
        NSString *cfg=[source stringByAppendingString:@".cfg"];
        NSString *undo=[source stringByAppendingString:@".previous"];
        NSArray *expected=@[@"org.one",@"org.two",@"org.three",@"org.four"];
        NSDictionary *input=@{@"swap_gb":@"2",@"swap_all_apps":@YES,@"jetsam":@YES,@"dry_run":@YES,@"swap_ripe_age":@"300",
            @"respring_request":@"old", @"protect_bids":@[@"org.one",@"org.two",@"org.three",@"org.four",
            @"com.apple.fake",@"org.one",@"a..b",@"bad/id",@42]};
        NSString *err=nil;
        assert(!SFOldRead(source,other,owner,&err) && err);
        assert(SFWrite(source,input,0600));
        NSData *bytes=[NSData dataWithContentsOfFile:source];
        NSDictionary *preview=SFOldRead(source,other,owner,&err);
        assert([preview[@"dryRun"] isEqual:@"开"] && !err && [preview[@"capacity"] isEqual:@"2 GB"] && [preview[@"whole"] isEqual:@"开"]);
        assert([preview[@"age"] isEqual:@"5 分钟"] && [SFOldAge(@172800) isEqual:@"48 小时"]);
        assert([SFOldAge(@YES) isEqual:@"未提供"] && [SFOldAge(@"999") isEqual:@"未知选项"]);
        assert([preview[@"ids"] isEqual:expected] && [preview[@"skipped"] intValue]==5);
        assert([SFOldCapacity(@4) isEqual:@"4 GB"] && ![SFOldCapacity(@YES) isEqual:@"1 GB"]);
        assert([SFOldSwitch(@"yes") isEqual:@"未提供"]);
        assert(![SFOldPreview(@{@"protect_bids":@"not an array"})[@"valid"] boolValue]);
        assert(SFWrite(other,(@{@"protect_bids":@[@"org.two"]}),0600));
        assert(!SFOldRead(source,other,owner,&err) && err);
        unlink(other.fileSystemRepresentation);
        assert(symlink(source.fileSystemRepresentation,other.fileSystemRepresentation)==0);
        assert(!SFOldRead(other,other,owner,&err));
        unlink(other.fileSystemRepresentation);
        NSDictionary *installed=@{@"org.four":@"Four",@"org.one":@"One",@"org.unlisted":@"Other"};
        NSArray *candidates=SFImportCandidates(preview,installed);
        assert([candidates isEqual:(@[@"org.one",@"org.four"])]);
        NSArray *prior=@[@"org.previous"];
        assert(SFSaveSelection(cfg,owner,prior,YES,&err));
        NSDictionary *first=SFRead(cfg,owner);
        assert(!SFMigrateList(cfg,undo,owner,first,candidates,candidates,&err));
        assert(SFSaveSelection(cfg,owner,prior,NO,&err));
        assert(!SFMigrateList(cfg,undo,owner,first,candidates,candidates,&err));
        NSDictionary *second=SFRead(cfg,owner);
        assert(!SFMigrateList(cfg,undo,owner,second,expected,expected,&err));
        assert(!SFMigrateList(cfg,undo,owner,second,candidates,@[],&err));
        assert(!SFMigrateList(cfg,undo,owner,second,candidates,@[@"org.unlisted"],&err));
        assert([SFRead(cfg,owner) isEqual:second] && !SFRead(undo,owner));
        assert(SFMigrateList(cfg,undo,owner,second,candidates,candidates,&err));
        NSDictionary *final=SFRead(cfg,owner);
        assert([final[@"protect_bids"] isEqual:candidates] && ![final[@"enabled"] boolValue]);
        assert(!final[@"swap_ripe_age"] && !final[@"dry_run"] && !final[@"jetsam"] && !final[@"swap_all_apps"] && !final[@"swap_gb"] && !final[@"respring_request"]);
        assert([SFReadBackup(undo,owner)[@"protect_bids"] isEqual:prior]);
        assert([bytes isEqual:[NSData dataWithContentsOfFile:source]]);
        NSDictionary *good=@{@"build":@"RH10",@"ts":@(time(NULL)),@"result":@"ready",@"error":@0,
            @"pending":@0,@"revision":SFRevision(final),@"phase":@"ready",@"active":@NO,
            @"selected":@2,@"confirmed":@0,@"attempted":@0,@"restored":@0,@"restoreAttempts":@0,
            @"uncertain":@0,@"released":@0};
        assert(!SFReceiptProblem(good,final) && SFReceiptProblem(good,first));
        assert(SFReceiptProblem(nil,nil));
        unlink(cfg.fileSystemRepresentation);
        assert(SFMigrateList(cfg,undo,owner,nil,candidates,candidates,&err));
        assert([SFReadBackup(undo,owner)[@"protect_bids"] isEqual:prior]);
        assert(SFWrite(cfg,@{@"bad":@YES},0600));
        assert(!SFMigrateList(cfg,undo,owner,SFRead(cfg,owner),candidates,candidates,&err));
        for (NSString *path in @[source,cfg,undo]) unlink(path.fileSystemRepresentation);
        puts("RH10 0.7.1/2.1.6 migration, filtering, conflicts, backup, fail-closed and receipt tests passed");
    }
}
