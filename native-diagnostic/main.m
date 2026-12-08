// Independent, read-only native compatibility probe. No kernel primitives.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <math.h>
#include <string.h>
#include <stdio.h>
#include <signal.h>
#include <stdlib.h>
#include <time.h>

static NSString * const Version = @"1.2.0~native-rc1";
static const NSUInteger Limit = 1024 * 1024;
static BOOL IsBool(id value) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}
static NSDictionary *Normalize(id root) {
    if (![root isKindOfClass:NSDictionary.class]) return @{@"valid":@NO,@"error":@"not_dictionary"};
    NSDictionary *p = root;
    id raw = p[@"swap_gb"] ?: @"2";
    double cap = 0;
    if ([raw isKindOfClass:NSString.class]) {
        NSScanner *scanner = [NSScanner scannerWithString:raw];
        scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        scanner.charactersToBeSkipped = nil;
        if (![scanner scanDouble:&cap] || !scanner.isAtEnd)
            return @{@"valid":@NO,@"error":@"invalid_capacity"};
    } else if ([raw isKindOfClass:NSNumber.class] && !IsBool(raw)) {
        cap = [raw doubleValue];
    } else return @{@"valid":@NO,@"error":@"invalid_capacity"};
    if (!isfinite(cap) || !(cap == 0.625 || cap == 1 || cap == 2 || cap == 3 || cap == 4))
        return @{@"valid":@NO,@"error":@"unsupported_capacity"};
    for (NSString *k in @[@"swap_all_apps",@"enable_apply",@"patch_vm_config"]) {
        if (p[k] && !IsBool(p[k])) return @{@"valid":@NO,@"error":@"invalid_boolean",@"key":k};
    }
    id bids = p[@"protect_bids"] ?: @[];
    if (![bids isKindOfClass:NSArray.class]) return @{@"valid":@NO,@"error":@"invalid_protection_list"};
    NSMutableSet *unique = [NSMutableSet set];
    for (id bid in bids) {
        if (![bid isKindOfClass:NSString.class] || ![bid length])
            return @{@"valid":@NO,@"error":@"invalid_protection_list"};
        [unique addObject:bid];
    }
    return @{@"valid":@YES,@"capacityGiB":@(cap),@"capacityStoredType":[raw isKindOfClass:NSString.class]?@"string":@"number",
        @"capacityPresent":@(p[@"swap_gb"] != nil),@"swapAllAppsRequested":p[@"swap_all_apps"] ?: @YES,
        @"protectedAppCount":@(unique.count),@"duplicateAppCount":@([bids count]-unique.count),
        @"legacyEnableRequested":p[@"enable_apply"] ?: @NO,@"legacyRipeAgePresent":@(p[@"swap_ripe_age"] != nil),
        @"policyApplied":@NO};
}
static NSDictionary *Parse(NSData *data) {
    if (!data || data.length == 0 || data.length > Limit)
        return @{@"valid":@NO,@"error":@"invalid_size"};
    NSError *error = nil;
    id p = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:&error];
    if (!p || error) return @{@"valid":@NO,@"error":@"invalid_plist"};
    return Normalize(p);
}
static NSDictionary *ReadFile(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if (fd < 0) {
        int e=errno;
        return @{@"path":path,@"available":@NO,@"errno":@(e),
                 @"errorMessage":[NSString stringWithUTF8String:strerror(e)] ?: @"unknown"};
    }
    struct stat a,b;
    if (fstat(fd,&a)!=0 || !S_ISREG(a.st_mode) || a.st_size<=0 || a.st_size>(off_t)Limit) {
        close(fd); return @{@"path":path,@"available":@NO,@"error":@"not_regular_or_invalid_size"};
    }
    NSMutableData *data = [NSMutableData dataWithCapacity:(NSUInteger)a.st_size];
    unsigned char buf[4096];
    BOOL ok = YES;
    for (;;) {
        ssize_t n = read(fd,buf,sizeof buf);
        if (n<0 && errno==EINTR) continue;
        if (n<0 || (n>0 && data.length+(NSUInteger)n>Limit)) {ok=NO;break;}
        if (n==0) break;
        [data appendBytes:buf length:(NSUInteger)n];
    }
    if (fstat(fd,&b)!=0 || a.st_dev!=b.st_dev || a.st_ino!=b.st_ino ||
        a.st_size!=b.st_size || a.st_mtimespec.tv_sec!=b.st_mtimespec.tv_sec ||
        a.st_mtimespec.tv_nsec!=b.st_mtimespec.tv_nsec || data.length!=(NSUInteger)a.st_size) ok=NO;
    close(fd);
    if (!ok) return @{@"path":path,@"available":@NO,@"error":@"read_failed_or_changed"};
    return @{@"path":path,@"available":@YES,@"identity":[NSString stringWithFormat:@"%llu:%llu",(unsigned long long)a.st_dev,(unsigned long long)a.st_ino],
        @"revision":@{@"size":@(a.st_size),@"mtimeSeconds":@(a.st_mtimespec.tv_sec),
                      @"mtimeNanoseconds":@(a.st_mtimespec.tv_nsec)},
        @"preferences":Parse(data)};
}
static NSString *ReadString(const char *key) {
    char buf[256]={0}; size_t n=sizeof(buf)-1;
    if (sysctlbyname(key,buf,&n,NULL,0)!=0 || n==0 || n>=sizeof(buf)) return @"unavailable";
    buf[n]=0; return [NSString stringWithUTF8String:buf] ?: @"unavailable";
}
static NSString *SwapAccessState(int rc, int error, size_t returned, size_t expected) {
    if (rc != 0) return (error == EPERM || error == EACCES) ? @"access_denied" : @"read_failed";
    return returned == expected ? @"available" : @"unexpected_structure_size";
}
static NSDictionary *ReadSwap(void) {
    struct {uint64_t total,avail,used;uint32_t pagesize;int32_t encrypted;} u={0};
    size_t reported=0;
    errno=0;
    int sizeRC=sysctlbyname("vm.swapusage",NULL,&reported,NULL,0);
    int sizeError=sizeRC ? errno : 0;
    size_t n=sizeof u;
    errno=0;
    int rc=sysctlbyname("vm.swapusage",&u,&n,NULL,0);
    int e=rc ? errno : 0;
    NSMutableDictionary *result=[@{@"available":@NO,@"sizeQueryRC":@(sizeRC),
      @"sizeQueryErrno":@(sizeError),@"reportedSize":@(reported),
      @"readRC":@(rc),@"readErrno":@(e),@"expectedSize":@(sizeof u),
      @"returnedSize":@(n),@"accessState":SwapAccessState(rc,e,n,sizeof u),
      @"source":@"direct_sysctlbyname"} mutableCopy];
    if (rc!=0) {
        result[@"error"]=@"sysctl_read_failed";
        result[@"errorMessage"]=[NSString stringWithUTF8String:strerror(e)] ?: @"unknown";
        return result;
    }
    if (n!=sizeof u) { result[@"error"]=@"unexpected_structure_size"; return result; }
    [result addEntriesFromDictionary:@{@"available":@YES,@"totalBytes":@(u.total),
      @"usedBytes":@(u.used),@"availableBytes":@(u.avail),@"pageSize":@(u.pagesize),
      @"encrypted":@(u.encrypted!=0)}];
    return result;
}
static NSArray *CandidatePaths(NSArray *homes) {
    NSMutableOrderedSet *paths=[NSMutableOrderedSet orderedSetWithArray:@[
      @"/var/mobile/Library/Preferences/com.gavin.swapfix.plist",
      @"/var/jb/var/mobile/Library/Preferences/com.gavin.swapfix.plist"]];
    // Only inspect the normal home/current directory supplied by this process.
    // Do not search other containers, resolve private roots, or change permissions.
    for (id home in homes) {
        if (![home isKindOfClass:NSString.class] || ![home isAbsolutePath]) continue;
        NSString *p=[home stringByStandardizingPath];
        if (![p.lastPathComponent isEqualToString:@"mobile"]) continue;
        [paths addObject:[p stringByAppendingPathComponent:@"Library/Preferences/com.gavin.swapfix.plist"]];
    }
    return paths.array;
}
static NSDictionary *SelectCandidates(NSArray *files) {
    NSMutableDictionary *unique=[NSMutableDictionary dictionary];
    for (NSDictionary *file in files) {
        if (![file[@"available"] boolValue]) continue;
        NSString *identity=file[@"identity"];
        if (identity.length && !unique[identity]) unique[identity]=file;
    }
    NSString *state=unique.count>1?@"multiple_distinct_files":
        (unique.count==1?@"candidate_found":@"no_readable_file");
    return @{@"preferencePathState":state,
      @"selectedPreference":unique.count==1?unique.allValues.firstObject:@{},
      @"uniqueReadableFiles":@(unique.count)};
}
static BOOL ConfigurationReadable(NSDictionary *report) {
    NSDictionary *p=report[@"selectedPreference"][@"preferences"];
    return [report[@"targetMatch"] boolValue] &&
        [report[@"preferencePathState"] isEqual:@"candidate_found"] &&
        [p[@"valid"] boolValue] && [p[@"capacityPresent"] boolValue];
}
static int DiagnosticExit(NSDictionary *report) {
    if (![report[@"targetMatch"] boolValue]) return 3;
    if (!ConfigurationReadable(report)) return 4;
    if (![report[@"swap"][@"available"] boolValue]) return 5;
    return 0;
}
static NSDictionary *Readiness(NSDictionary *report) {
    BOOL config=ConfigurationReadable(report);
    BOOL swap=[report[@"swap"][@"available"] boolValue];
    return @{@"configurationReadPassed":@(config),
        @"directSwapReadPassed":@(swap),
        @"configurationOnlyExitCode":@([report[@"targetMatch"] boolValue] ? (config ? 0 : 4) : 3),
        @"uiMatchConfirmed":@NO,@"policyVerified":@NO,
        @"externalSwapStatisticsIncluded":@NO};
}
static NSDictionary *ProbeWithSwap(BOOL readSwap) {
    NSString *device=ReadString("hw.machine"),*build=ReadString("kern.osversion");
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSArray *homes=@[env[@"HOME"] ?: @"",NSHomeDirectory() ?: @"",
       NSFileManager.defaultManager.currentDirectoryPath ?: @""];
    NSMutableArray *files=[NSMutableArray array];
    for (NSString *path in CandidatePaths(homes)) [files addObject:ReadFile(path)];
    NSMutableDictionary *report=[@{@"version":Version,@"mode":@"diagnostic_only",
       @"device":device,@"build":build,
       @"targetMatch":@([device isEqual:@"iPhone15,3"]&&[build isEqual:@"20F66"]),
       @"time":@([[NSDate date] timeIntervalSince1970]),@"candidates":files,
       @"swap":readSwap ? ReadSwap() : @{@"available":@NO,@"accessState":@"not_requested"},
       @"kernelPrimitiveUsed":@NO,@"kernelWritePerformed":@NO,
       @"policyApplied":@NO} mutableCopy];
    [report addEntriesFromDictionary:SelectCandidates(files)];
    report[@"diagnosticExitCode"]=@(DiagnosticExit(report));
    report[@"readiness"]=Readiness(report);
    return report;
}
static NSDictionary *Probe(void) { return ProbeWithSwap(YES); }
// User-supplied screen values are a comparison, not automated UI inspection.
static NSDictionary *CompareUI(NSDictionary *report, NSNumber *capacity, NSNumber *appCount) {
    BOOL readable=ConfigurationReadable(report);
    NSDictionary *p=report[@"selectedPreference"][@"preferences"];
    BOOL cap=readable && [p[@"capacityGiB"] isEqualToNumber:capacity];
    BOOL apps=readable && [p[@"protectedAppCount"] isEqualToNumber:appCount];
    return @{@"source":@"user_reported_ui_values",@"expectedCapacityGiB":capacity,
      @"expectedProtectedAppCount":appCount,@"configurationReadable":@(readable),
      @"capacityMatches":@(cap),@"protectedAppCountMatches":@(apps),
      @"reportedUIValuesMatch":@(cap && apps),@"automatedUIInspection":@NO,
      @"policyVerified":@NO};
}
static NSNumber *ParseCount(NSString *value) {
    if (!value.length || value.length>6) return nil;
    NSUInteger n=0;
    for (NSUInteger i=0;i<value.length;i++) {
        unichar c=[value characterAtIndex:i];
        if (c<'0'||c>'9') return nil;
        n=n*10+(c-'0');
    }
    return @(n);
}
static NSDictionary *Observation(NSDictionary *report, NSDictionary *prior, NSUInteger index) {
    BOOL ok=ConfigurationReadable(report);
    NSDictionary *file=report[@"selectedPreference"] ?: @{};
    NSDictionary *prefs=ok ? file[@"preferences"] : @{};
    BOOL comparable=ok && [prior[@"configurationReadable"] boolValue];
    BOOL summaryChanged=comparable && ![prior[@"preferences"] isEqual:prefs];
    BOOL revisionChanged=comparable && (![prior[@"identity"] isEqual:file[@"identity"]] ||
        ![prior[@"revision"] isEqual:file[@"revision"]]);
    return @{@"sample":@(index),@"time":report[@"time"] ?: @0,
      @"targetMatch":report[@"targetMatch"] ?: @NO,
      @"configurationReadable":@(ok),@"preferencePathState":report[@"preferencePathState"] ?: @"unknown",
      @"identity":file[@"identity"] ?: @"",@"revision":file[@"revision"] ?: @{},
      @"preferences":prefs,@"comparableToPrior":@(comparable),
      @"summaryChanged":@(summaryChanged),@"fileRevisionChanged":@(revisionChanged)};
}
static BOOL PrintJSON(NSDictionary *report, BOOL pretty) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:report options:pretty?NSJSONWritingPrettyPrinted:0 error:NULL];
    return data && fwrite(data.bytes,1,data.length,stdout)==data.length &&
        fputc('\n',stdout)!=EOF && fflush(stdout)==0;
}
static int Observe(void) {
    NSDictionary *prior=nil;
    NSUInteger readable=0,summaryChanges=0,revisionChanges=0;
    BOOL target=YES;
    for (NSUInteger i=1;i<=4;i++) {
        @autoreleasepool {
            NSDictionary *sample=Observation(Probe(),prior,i);
            if (![sample[@"targetMatch"] boolValue]) target=NO;
            readable += [sample[@"configurationReadable"] boolValue] ? 1 : 0;
            summaryChanges += [sample[@"summaryChanged"] boolValue] ? 1 : 0;
            revisionChanges += [sample[@"fileRevisionChanged"] boolValue] ? 1 : 0;
            if (!PrintJSON(sample,NO)) return 1;
            prior=sample;
        }
        if (!target) break;
        if (i<4) [NSThread sleepForTimeInterval:5.0];
    }
    int code=!target?3:(readable==4?0:4);
    if (!PrintJSON(@{@"version":Version,@"mode":@"bounded_read_only_observation",
       @"plannedSamples":@4,@"readableSamples":@(readable),
       @"normalizedSummaryChanges":@(summaryChanges),@"fileRevisionChanges":@(revisionChanges),
       @"changeRequiredForSuccess":@NO,@"continuousMonitoring":@NO,@"policyVerified":@NO,
       @"kernelWritePerformed":@NO,@"observationExitCode":@(code)},NO)) return 1;
    return code;
}
// Explicitly launched, bounded configuration-only worker. No daemon installation.
static volatile sig_atomic_t StopSignal=0;
static void OnStop(int sig) { StopSignal=sig; }
static BOOL InstallStopHandlers(void) {
    struct sigaction sa={0};
    sa.sa_handler=OnStop;
    sigemptyset(&sa.sa_mask);
    return sigaction(SIGINT,&sa,NULL)==0 && sigaction(SIGTERM,&sa,NULL)==0;
}
static NSString *WorkerEvent(NSDictionary *sample, NSDictionary *prior) {
    if (![sample[@"targetMatch"] boolValue]) return @"target_mismatch";
    BOOL ok=[sample[@"configurationReadable"] boolValue];
    BOOL previous=[prior[@"configurationReadable"] boolValue];
    if (!ok) return !prior || previous ? @"degraded" : @"unavailable";
    if (!prior) return @"ready";
    if (!previous) return @"recovered";
    if ([sample[@"summaryChanged"] boolValue]) return @"configuration_changed";
    if ([sample[@"fileRevisionChanged"] boolValue]) return @"file_revision_changed";
    return @"steady";
}
static NSDictionary *FixtureReport(NSUInteger index) {
    // All data is synthetic and in memory; no device or file access.
    NSMutableDictionary *r=[NSMutableDictionary dictionaryWithDictionary:@{
        @"targetMatch":@YES,@"time":@(index),@"preferencePathState":@"candidate_found"}];
    if (index==4) {
        r[@"preferencePathState"]=@"no_readable_file";
        r[@"selectedPreference"]=@{};
    } else {
        NSString *cap=index<3?@"2":@"3";
        r[@"selectedPreference"]=@{@"identity":@"fixture",
           @"revision":@{@"size":@100,@"mtimeSeconds":@(index<3?1:2)},
           @"preferences":Normalize(@{@"swap_gb":cap,@"protect_bids":@[@"example.app"]})};
    }
    return r;
}
static void InterruptibleWait(unsigned milliseconds) {
    // Short waits also bound shutdown latency if a signal arrives just before a wait.
    for (unsigned elapsed=0; elapsed<milliseconds && !StopSignal; elapsed+=100) {
        unsigned slice=milliseconds-elapsed<100?milliseconds-elapsed:100;
        struct timespec ts={0,(long)slice*1000000L};
        while (!StopSignal && nanosleep(&ts,&ts)==-1 && errno==EINTR) {}
    }
}
// Actual filesystem fixture: only a new private temporary directory is used.
static NSDictionary *FixtureFileReport(NSUInteger index, NSString *path) {
    NSError *error=nil;
    if (index==1 || index==3 || index==6) {
        NSString *cap=index==1?@"2":@"3";
        NSData *data=[NSPropertyListSerialization dataWithPropertyList:
          @{@"swap_gb":cap,@"protect_bids":@[@"example.app"]}
          format:index==6?NSPropertyListBinaryFormat_v1_0:NSPropertyListXMLFormat_v1_0
          options:0 error:&error];
        if (!data || ![data writeToFile:path options:NSDataWritingAtomic error:&error]) return nil;
    } else if (index==4) {
        NSData *bad=[@"<plist><dict><key>swap_gb</key>" dataUsingEncoding:NSUTF8StringEncoding];
        if (![bad writeToFile:path options:NSDataWritingAtomic error:&error]) return nil;
    } else if (index==5) {
        if (![NSFileManager.defaultManager removeItemAtPath:path error:&error]) return nil;
    }
    NSMutableDictionary *r=[SelectCandidates(@[ReadFile(path)]) mutableCopy];
    r[@"targetMatch"]=@YES; // synthetic target, not device verification
    r[@"time"]=@([[NSDate date] timeIntervalSince1970]);
    return r;
}
static int Worker(NSInteger mode, NSString *fixturePath, BOOL emit, NSDictionary **summaryOut) {
    BOOL fixture=mode!=0;
    NSString *kind=mode==2?@"temporary_file":(fixture?@"in_memory":@"device_configuration");
    StopSignal=0;
    if (!InstallStopHandlers()) return 1;
    NSUInteger planned=mode==1?6:7, readable=0, sampled=0, failures=0, recovered=0, changed=0, revisions=0;
    unsigned interval=fixture?500:5000;
    BOOL target=YES;
    NSDictionary *prior=nil;
    if (emit && !PrintJSON(@{@"event":@"worker_started",@"version":Version,@"syntheticFixture":@(fixture),@"fixtureKind":kind,
      @"plannedSamples":@(planned),@"intervalMilliseconds":@(interval),
      @"automaticService":@NO,@"kernelWritePerformed":@NO},NO)) return 1;
    for (NSUInteger i=1;i<=planned && !StopSignal;i++) {
        @autoreleasepool {
            NSDictionary *report=mode==2?FixtureFileReport(i,fixturePath):(fixture?FixtureReport(i):ProbeWithSwap(NO));
            if (!report) {
                if (emit) PrintJSON(@{@"event":@"fixture_setup_failed",@"sample":@(i),@"syntheticFixture":@YES},NO);
                return 1;
            }
            NSDictionary *sample=Observation(report,prior,i);
            NSString *event=WorkerEvent(sample,prior);
            sampled++;
            if (![sample[@"targetMatch"] boolValue]) target=NO;
            if ([sample[@"configurationReadable"] boolValue]) readable++; else failures++;
            if ([event isEqual:@"recovered"]) recovered++;
            if ([sample[@"summaryChanged"] boolValue]) changed++;
            if ([sample[@"fileRevisionChanged"] boolValue]) revisions++;
            NSMutableDictionary *line=[sample mutableCopy];
            line[@"event"]=event; line[@"syntheticFixture"]=@(fixture);
            if (![sample[@"configurationReadable"] boolValue]) {
                NSDictionary *p=report[@"selectedPreference"][@"preferences"];
                line[@"configurationIssue"]=p[@"error"] ?: report[@"preferencePathState"] ?: @"unknown";
            }
            // Keep report paths and application identifiers out of worker output.
            if (emit && !PrintJSON(line,NO)) return 1;
            prior=sample;
        }
        if (!target || StopSignal || i==planned) break;
        InterruptibleWait(interval);
    }
    int sig=(int)StopSignal;
    int code=sig?128+sig:(!target?3:(failures?4:0));
    NSString *reason=sig?@"signal":(!target?@"target_mismatch":@"completed");
    NSDictionary *summary=@{@"event":@"worker_stopped",@"version":Version,@"syntheticFixture":@(fixture),@"fixtureKind":kind,
      @"stopReason":reason,@"stopSignal":@(sig),@"plannedSamples":@(planned),
      @"sampled":@(sampled),@"readableSamples":@(readable),@"failedSamples":@(failures),
      @"recoveries":@(recovered),@"normalizedSummaryChanges":@(changed),
      @"fileRevisionChanges":@(revisions),@"workerExitCode":@(code),
      @"automaticService":@NO,@"kernelWritePerformed":@NO,@"policyVerified":@NO};
    if (summaryOut) *summaryOut=summary;
    if (emit && !PrintJSON(summary,NO)) return 1;
    return code;
}
static int WorkerFileFixture(BOOL emit, NSDictionary **summaryOut, BOOL *cleanedOut) {
    NSString *pattern=[NSTemporaryDirectory() stringByAppendingPathComponent:@"swapfix-fixture-XXXXXX"];
    char *buffer=strdup(pattern.fileSystemRepresentation);
    if (!buffer) return 1;
    char *created=mkdtemp(buffer);
    NSString *dir=created?[NSString stringWithUTF8String:created]:nil;
    if (!dir) { if (created) rmdir(created); free(buffer); return 1; }
    free(buffer);
    int rc=1;
    BOOL cleaned=NO;
    @try {
        rc=Worker(2,[dir stringByAppendingPathComponent:@"fixture.plist"],emit,summaryOut);
    } @finally {
        cleaned=[NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
    }
    if (cleanedOut) *cleanedOut=cleaned;
    if (emit && !PrintJSON(@{@"event":@"fixture_cleanup",@"syntheticFixture":@YES,
        @"temporaryDirectoryRemoved":@(cleaned)},NO)) return 1;
    return cleaned?rc:1;
}
static BOOL LivePassed(NSDictionary *s, int rc) {
    return rc==0 && [s[@"sampled"] isEqual:@7] && [s[@"readableSamples"] isEqual:@7] &&
        [s[@"failedSamples"] isEqual:@0] && [s[@"stopReason"] isEqual:@"completed"] &&
        ![s[@"syntheticFixture"] boolValue];
}
static BOOL FileFixturePassed(NSDictionary *s, int rc, BOOL cleaned) {
    return rc==4 && cleaned && [s[@"sampled"] isEqual:@7] && [s[@"readableSamples"] isEqual:@5] &&
        [s[@"failedSamples"] isEqual:@2] && [s[@"recoveries"] isEqual:@1] &&
        [s[@"normalizedSummaryChanges"] isEqual:@1] && [s[@"fileRevisionChanges"] isEqual:@1] &&
        [s[@"stopReason"] isEqual:@"completed"] && [s[@"fixtureKind"] isEqual:@"temporary_file"] &&
        [s[@"syntheticFixture"] boolValue];
}
static int SelfTest(BOOL emit) {
    NSUInteger count=0;
    NSArray *valid=@[@"0.625",@"1",@"2.00",@"3",@"4",@2,@0.625];
    for (id cap in valid) {
        NSDictionary *p=Normalize(@{@"swap_gb":cap,@"swap_all_apps":@YES,@"protect_bids":@[@"example.app",@"example.app"]});
        if (![p[@"valid"] boolValue] || ![p[@"protectedAppCount"] isEqual:@1] || [p[@"policyApplied"] boolValue]) return 1;
        count++;
    }
    NSArray *invalid=@[@{@"swap_gb":@"2garbage"},@{@"swap_gb":@"NaN"},@{@"swap_gb":@YES},@{@"swap_gb":@1.5},
      @{@"enable_apply":@"false"},@{@"enable_apply":@1},@{@"protect_bids":@[@1]},@[]];
    for (id p in invalid) { if ([Normalize(p)[@"valid"] boolValue]) return 1; count++; }
    NSData *broken=[@"<plist><dict><key>enable_apply</key><false/><key>swap_all_apps</key><true/>" dataUsingEncoding:NSUTF8StringEncoding];
    if ([Parse(broken)[@"valid"] boolValue]) return 1;
    count++;
    for (NSNumber *format in @[@(NSPropertyListXMLFormat_v1_0),@(NSPropertyListBinaryFormat_v1_0)]) {
        NSData *d=[NSPropertyListSerialization dataWithPropertyList:@{@"swap_gb":@"2",@"enable_apply":@YES} format:format.unsignedIntegerValue options:0 error:NULL];
        NSDictionary *p=Parse(d);
        if (![p[@"valid"] boolValue]||![p[@"legacyEnableRequested"] boolValue]||[p[@"policyApplied"] boolValue]) return 1;
        count++;
    }
    NSArray *paths=CandidatePaths(@[@"/var/mobile",@"/example/mobile",@"/example/mobile/",@"/var/root",@"/example/other",@"relative/mobile"]);
    if (paths.count!=3 || ![paths containsObject:@"/example/mobile/Library/Preferences/com.gavin.swapfix.plist"]) return 1;
    count++;
    NSDictionary *a=@{@"available":@YES,@"identity":@"1:2",@"preferences":Normalize(@{@"swap_gb":@"2"})};
    NSDictionary *alias=@{@"available":@YES,@"identity":@"1:2"};
    NSDictionary *other=@{@"available":@YES,@"identity":@"1:3"};
    if (![SelectCandidates(@[a,alias])[@"preferencePathState"] isEqual:@"candidate_found"]) return 1; count++;
    if (![SelectCandidates(@[a,other])[@"preferencePathState"] isEqual:@"multiple_distinct_files"]) return 1; count++;
    if (![SelectCandidates(@[@{@"available":@NO}])[@"preferencePathState"] isEqual:@"no_readable_file"]) return 1; count++;
    NSMutableDictionary *report=[SelectCandidates(@[a]) mutableCopy];
    report[@"targetMatch"]=@YES; report[@"swap"]=@{@"available":@YES};
    if (DiagnosticExit(report)!=0) return 1; count++;
    report[@"swap"]=@{@"available":@NO};
    if (DiagnosticExit(report)!=5) return 1; count++;
    report[@"selectedPreference"]=@{@"preferences":Normalize(@{})};
    if (DiagnosticExit(report)!=4) return 1; count++;
    report[@"targetMatch"]=@NO;
    if (DiagnosticExit(report)!=3) return 1; count++;
    if (![SwapAccessState(-1,EPERM,32,32) isEqual:@"access_denied"]) return 1; count++;
    if (![SwapAccessState(-1,EACCES,32,32) isEqual:@"access_denied"]) return 1; count++;
    if (![SwapAccessState(-1,EINVAL,32,32) isEqual:@"read_failed"]) return 1; count++;
    if (![SwapAccessState(0,0,24,32) isEqual:@"unexpected_structure_size"]) return 1; count++;
    if (![SwapAccessState(0,0,32,32) isEqual:@"available"]) return 1; count++;
    report=[SelectCandidates(@[a]) mutableCopy];
    report[@"targetMatch"]=@YES; report[@"swap"]=@{@"available":@NO};
    NSDictionary *ready=Readiness(report);
    if (![ready[@"configurationReadPassed"] boolValue] || [ready[@"directSwapReadPassed"] boolValue] ||
        [ready[@"configurationOnlyExitCode"] intValue]!=0 || DiagnosticExit(report)!=5) return 1; count++;
    if ([ready[@"uiMatchConfirmed"] boolValue] || [ready[@"policyVerified"] boolValue] ||
        [ready[@"externalSwapStatisticsIncluded"] boolValue]) return 1; count++;
    report=[SelectCandidates(@[a]) mutableCopy];
    report[@"targetMatch"]=@YES;
    if (![CompareUI(report,@2,@0)[@"reportedUIValuesMatch"] boolValue]) return 1; count++;
    if ([CompareUI(report,@3,@0)[@"reportedUIValuesMatch"] boolValue]) return 1; count++;
    if ([CompareUI(report,@2,@1)[@"reportedUIValuesMatch"] boolValue]) return 1; count++;
    if ([CompareUI(report,@2,@0)[@"automatedUIInspection"] boolValue]) return 1; count++;
    if (![ParseCount(@"1") isEqual:@1] || ![ParseCount(@"0") isEqual:@0]) return 1; count++;
    if (ParseCount(@"-1") || ParseCount(@"1x") || ParseCount(@"") || ParseCount(@"1000000")) return 1; count++;
    NSDictionary *first=Observation(report,nil,1);
    if ([first[@"comparableToPrior"] boolValue]) return 1; count++;
    NSDictionary *second=Observation(report,first,2);
    if (![second[@"comparableToPrior"] boolValue] || [second[@"summaryChanged"] boolValue]) return 1; count++;
    NSMutableDictionary *changed=[a mutableCopy];
    changed[@"preferences"]=Normalize(@{@"swap_gb":@"3"});
    report[@"selectedPreference"]=changed;
    NSDictionary *third=Observation(report,second,3);
    if (![third[@"summaryChanged"] boolValue]) return 1; count++;
    changed[@"revision"]=@{@"size":@42};
    NSDictionary *fourth=Observation(report,third,4);
    if (![fourth[@"fileRevisionChanged"] boolValue] || [fourth[@"summaryChanged"] boolValue]) return 1; count++;
    report[@"preferencePathState"]=@"no_readable_file";
    if ([Observation(report,fourth,5)[@"configurationReadable"] boolValue]) return 1; count++;
    if ([CompareUI(report,@3,@0)[@"reportedUIValuesMatch"] boolValue]) return 1; count++;
    NSDictionary *p0=Observation(FixtureReport(1),nil,1);
    if (![WorkerEvent(p0,nil) isEqual:@"ready"]) return 1; count++;
    NSDictionary *p1=Observation(FixtureReport(2),p0,2);
    if (![WorkerEvent(p1,p0) isEqual:@"steady"]) return 1; count++;
    NSDictionary *p2=Observation(FixtureReport(3),p1,3);
    if (![WorkerEvent(p2,p1) isEqual:@"configuration_changed"]) return 1; count++;
    NSDictionary *p3=Observation(FixtureReport(4),p2,4);
    if (![WorkerEvent(p3,p2) isEqual:@"degraded"]) return 1; count++;
    if (![WorkerEvent(p3,p3) isEqual:@"unavailable"]) return 1; count++;
    NSDictionary *p4=Observation(FixtureReport(5),p3,5);
    if (![WorkerEvent(p4,p3) isEqual:@"recovered"]) return 1; count++;
    NSMutableDictionary *m=[p4 mutableCopy];
    m[@"targetMatch"]=@NO;
    if (![WorkerEvent(m,p3) isEqual:@"target_mismatch"]) return 1; count++;
    m=[p4 mutableCopy]; m[@"fileRevisionChanged"]=@YES; m[@"summaryChanged"]=@NO;
    if (![WorkerEvent(m,p4) isEqual:@"file_revision_changed"]) return 1; count++;
    NSDictionary *live=@{@"sampled":@7,@"readableSamples":@7,@"failedSamples":@0,
       @"stopReason":@"completed",@"syntheticFixture":@NO};
    NSDictionary *disk=@{@"sampled":@7,@"readableSamples":@5,@"failedSamples":@2,
       @"recoveries":@1,@"normalizedSummaryChanges":@1,@"fileRevisionChanges":@1,
       @"stopReason":@"completed",@"fixtureKind":@"temporary_file",@"syntheticFixture":@YES};
    if (!LivePassed(live,0) || LivePassed(live,4)) return 1; count++;
    if (LivePassed(@{},0)) return 1; count++;
    if (!FileFixturePassed(disk,4,YES)) return 1; count++;
    if (FileFixturePassed(disk,0,YES) || FileFixturePassed(disk,4,NO)) return 1; count++;
    if (FileFixturePassed(@{},4,YES)) return 1; count++;
    if (emit) printf("PASS %lu isolated checks\n",(unsigned long)count);
    return 0;
}
// One compact acceptance result. Direct swap access remains independent.
static int Acceptance(NSNumber *cap, NSNumber *apps) {
    int self=SelfTest(NO), liveRC=-1, fixtureRC=-1;
    BOOL cleaned=NO, liveOK=NO, fixtureOK=NO;
    NSDictionary *initial=Probe(), *final=nil, *live=nil, *fixture=nil;
    NSDictionary *firstUI=CompareUI(initial,cap,apps), *lastUI=nil;
    int code=0;
    if (self!=0) code=1;
    else if (![initial[@"targetMatch"] boolValue]) code=3;
    else if (!ConfigurationReadable(initial)) code=4;
    else if (![firstUI[@"reportedUIValuesMatch"] boolValue]) code=6;
    if (!code) {
        liveRC=Worker(0,nil,NO,&live);
        liveOK=LivePassed(live,liveRC);
        if (!liveOK) code=liveRC?liveRC:7;
    }
    if (!code) {
        fixtureRC=WorkerFileFixture(NO,&fixture,&cleaned);
        fixtureOK=FileFixturePassed(fixture,fixtureRC,cleaned);
        if (!fixtureOK) code=fixtureRC>=128?fixtureRC:7;
    }
    if (!code) {
        final=ProbeWithSwap(NO);
        lastUI=CompareUI(final,cap,apps);
        if (![final[@"targetMatch"] boolValue]) code=3;
        else if (!ConfigurationReadable(final)) code=4;
        else if (![lastUI[@"reportedUIValuesMatch"] boolValue]) code=6;
    }
    NSDictionary *out=@{@"version":Version,@"mode":@"read_only_integration_acceptance",
       @"selfTestPassed":@(self==0),@"initialUIComparison":firstUI,
       @"finalUIComparison":lastUI ?: @{},@"liveWorkerPassed":@(liveOK),
       @"liveWorker":live ?: @{},@"liveWorkerExit":@(liveRC),
       @"temporaryFixturePassed":@(fixtureOK),@"temporaryFixture":fixture ?: @{},
       @"temporaryFixtureExit":@(fixtureRC),@"temporaryDirectoryRemoved":@(cleaned),
       @"directSwap":initial[@"swap"] ?: @{},@"directSwapReadPassed":initial[@"readiness"][@"directSwapReadPassed"] ?: @NO,
       @"readOnlyIntegrationPassed":@(code==0),@"acceptanceExitCode":@(code),
       @"automaticService":@NO,@"kernelWritePerformed":@NO,@"policyVerified":@NO,
       @"fullNativeReplacement":@NO};
    if (!PrintJSON(out,YES)) return 1;
    return code;
}
int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc==2 && strcmp(argv[1],"--self-test")==0) return SelfTest(YES);
        if (argc==2 && strcmp(argv[1],"--observe")==0) return Observe();
        if (argc==2 && strcmp(argv[1],"--worker")==0) return Worker(0,nil,YES,NULL);
        if (argc==2 && strcmp(argv[1],"--worker-fixture")==0) return Worker(1,nil,YES,NULL);
        if (argc==2 && strcmp(argv[1],"--worker-file-fixture")==0) return WorkerFileFixture(YES,NULL,NULL);
        if (argc==4 && (strcmp(argv[1],"--verify-ui")==0 || strcmp(argv[1],"--acceptance")==0)) {
            NSString *cap=[NSString stringWithUTF8String:argv[2]];
            NSNumber *apps=ParseCount([NSString stringWithUTF8String:argv[3]]);
            if (!cap || !apps) return 2;
            NSDictionary *normalized=Normalize(@{@"swap_gb":cap});
            if (![normalized[@"valid"] boolValue]) return 2;
            if (strcmp(argv[1],"--acceptance")==0) return Acceptance(normalized[@"capacityGiB"],apps);
            NSDictionary *report=Probe();
            NSDictionary *comparison=CompareUI(report,normalized[@"capacityGiB"],apps);
            int code=![report[@"targetMatch"] boolValue]?3:
                (!ConfigurationReadable(report)?4:([comparison[@"reportedUIValuesMatch"] boolValue]?0:6));
            NSDictionary *output=@{@"version":Version,@"mode":@"manual_ui_comparison",
              @"comparison":comparison,@"preferences":report[@"selectedPreference"][@"preferences"] ?: @{},
              @"directSwapReadPassed":report[@"readiness"][@"directSwapReadPassed"],
              @"kernelWritePerformed":@NO,@"comparisonExitCode":@(code)};
            if (!PrintJSON(output,YES)) return 1;
            return code;
        }
        BOOL configOnly=argc==2 && strcmp(argv[1],"--check-config")==0;
        if (argc!=2 || (!configOnly && strcmp(argv[1],"--probe")!=0)) {
            fprintf(stderr,"usage: swapfix-native-probe --probe | --check-config | --verify-ui CAPACITY_GIB APP_COUNT | --observe | --worker | --worker-fixture | --worker-file-fixture | --acceptance CAPACITY_GIB APP_COUNT | --self-test\n"); return 2;
        }
        NSDictionary *report=Probe();
        if (!PrintJSON(report,YES)) return 1;
        return configOnly ? [Readiness(report)[@"configurationOnlyExitCode"] intValue] : DiagnosticExit(report);
    }
}
