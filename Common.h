#pragma once
#import <Foundation/Foundation.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <errno.h>
#include <time.h>
#include <unistd.h>
#include "Policy.h"
#ifndef SF_HOST_TEST
#include <roothide.h>
#define SFConfigPath jbroot(@"/var/mobile/Library/Preferences/com.swapfix.rh071.plist")
#define SFBackupPath jbroot(@"/var/mobile/Library/Preferences/com.swapfix.rh071.backup.plist")
#define SFUndoPath jbroot(@"/var/mobile/Library/Preferences/com.swapfix.rh071.previous.plist")
#define SFProbeEvent "com.swapfix.rh071.snapshot.v10"
#define SFProbeFile jbroot(@"/var/lib/swapfix071/snapshot.plist")
#define SFStatusPath jbroot(@"/var/lib/swapfix071/status.plist")
#define SFJournalPath jbroot(@"/var/lib/swapfix071/leases.plist")
#endif

static inline BOOL SFTarget(void) {
    struct utsname u={0}; char build[64]={0}; size_t n=sizeof(build)-1;
    return !uname(&u) && !sysctlbyname("kern.osversion",build,&n,NULL,0) && SFDevice(u.machine,build);
}

static inline BOOL SFValidID(id bid) {
    if (![bid isKindOfClass:NSString.class] || [bid length] < 3 || [bid length] > 255 ||
        ![bid containsString:@"."] || [[bid lowercaseString] hasPrefix:@"com.apple."]) return NO;
    NSCharacterSet *ok=[NSCharacterSet characterSetWithCharactersInString:
        @"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz.-"];
    return [bid rangeOfCharacterFromSet:ok.invertedSet].location == NSNotFound;
}

static inline NSDictionary *SFConfig(id raw) {
    if (![raw isKindOfClass:NSDictionary.class]) return nil;
    NSArray *ids=raw[@"protect_bids"];
    NSNumber *enabled=raw[@"enabled"];
    if (![ids isKindOfClass:NSArray.class] || ids.count>SFMaxApps ||
        ![enabled isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)enabled)!=CFBooleanGetTypeID()) return nil;
    for (id bid in ids) if (!SFValidID(bid)) return nil;
    if ((enabled.boolValue && !ids.count) || [NSSet setWithArray:ids].count!=ids.count) return nil;
    return @{@"protect_bids":ids,@"enabled":enabled};
}

// Build the same wire format for panel changes, backup and restore. Objective-C
// boxes a C logical expression as an int, which fails the CFBoolean check above.
static inline NSDictionary *SFPanelConfig(NSArray *ids, BOOL enabled) {
    if (![ids isKindOfClass:NSArray.class]) return nil;
    NSNumber *flag=(enabled && ids.count>0) ? @YES : @NO;
    return SFConfig(@{@"protect_bids":[ids copy],@"enabled":flag});
}

// Bound the input before parsing a file that can be changed by mobile.
static inline NSDictionary *SFRead(NSString *path, uid_t owner) {
    if (!path.length) return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    if (fd<0) return nil;
    struct stat s;
    if (fstat(fd,&s) || !S_ISREG(s.st_mode) || s.st_uid!=owner || s.st_size<1 ||
        s.st_size>16384 || s.st_nlink!=1 || (s.st_mode&0022)) { close(fd); return nil; }
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)s.st_size];
    size_t off=0;
    while (off<data.length) {
        ssize_t n=read(fd,(uint8_t *)data.mutableBytes+off,data.length-off);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) break;
        off+=(size_t)n;
    }
    close(fd);
    if (off!=data.length) return nil;
    id obj=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}
static inline BOOL SFWriteError(NSString **reason, NSString *stage, int code) {
    if (reason) *reason=code ? [NSString stringWithFormat:@"%@（errno %d，%s）",stage,code,strerror(code)] : stage;
    return NO;
}
static inline BOOL SFWriteChecked(NSString *path, NSDictionary *value, mode_t mode, NSString **reason) {
    if (reason) *reason=nil;
    if (!path.length || !value) return SFWriteError(reason,@"配置路径或内容为空",0);
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data.length || data.length>16384) return SFWriteError(reason,@"配置编码失败或超出大小限制",0);
    NSString *tmp=[path stringByAppendingPathExtension:NSUUID.UUID.UUIDString];
    int fd=open(tmp.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_CLOEXEC|O_NOFOLLOW,0600);
    if (fd<0) return SFWriteError(reason,@"创建临时文件失败",errno);
    int err=0;
    NSString *stage=@"写入文件失败";
    size_t off=0;
    while (off<data.length) {
        ssize_t n=write(fd,(const uint8_t *)data.bytes+off,data.length-off);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) { err=n<0 ? errno : EIO; break; }
        off+=(size_t)n;
    }
    // A mobile preference file is created private. Never widen its permissions.
    if (!err && mode!=0600 && fchmod(fd,mode)) { err=errno; stage=@"设置文件权限失败"; }
    if (!err && fsync(fd)) { err=errno; stage=@"同步文件失败"; }
    if (close(fd) && !err) { err=errno; stage=@"关闭文件失败"; }
    if (!err && rename(tmp.fileSystemRepresentation,path.fileSystemRepresentation)) {
        err=errno; stage=@"替换配置失败";
    }
    if (err) {
        unlink(tmp.fileSystemRepresentation);
        return SFWriteError(reason,stage,err);
    }
    return YES;
}
static inline BOOL SFWrite(NSString *path, NSDictionary *value, mode_t mode) {
    return SFWriteChecked(path,value,mode,NULL);
}
static inline BOOL SFSaveSelection(NSString *path, uid_t owner, NSArray *ids, BOOL enabled, NSString **reason) {
    NSDictionary *d=SFPanelConfig(ids,enabled);
    if (!d) return SFWriteError(reason,@"选择列表校验失败，请检查 App 数量或标识",0);
    if (geteuid()!=owner) return SFWriteError(reason,@"设置进程的用户身份与配置属主不一致",0);
    NSMutableDictionary *stored=[d mutableCopy];
    stored[@"revision"]=NSUUID.UUID.UUIDString;
    stored[@"savedAt"]=@((long long)time(NULL));
    if (!SFWriteChecked(path,stored,0600,reason)) return NO;
    if (![SFRead(path,owner) isEqual:stored])
        return SFWriteError(reason,@"文件已写入，但回读校验未通过，请重新打开设置确认",0);
    return YES;
}
static inline NSDictionary *SFSwapSample(void) {
    struct { uint64_t total, avail, used; uint32_t page; int32_t encrypted; } u={0};
    size_t n=sizeof(u);
    if (sysctlbyname("vm.swapusage",&u,&n,NULL,0) || n<24 || u.used>u.total || u.avail>u.total ||
        u.avail > u.total-u.used) return nil;
    id crypt=NSNull.null;
    if (n==sizeof(u) && (u.encrypted==0 || u.encrypted==1)) crypt=u.encrypted ? @YES : @NO;
    return @{@"totalBytes":@(u.total),@"usedBytes":@(u.used),@"freeBytes":@(u.avail),@"encrypted":crypt};
}
static inline NSString *SFSwapDescription(NSDictionary *sample) {
    if (!sample) return @"系统未提供有效的 Swap 数值";
    double total=[sample[@"totalBytes"] doubleValue], used=[sample[@"usedBytes"] doubleValue];
    if (!total) return @"当前已分配 0 MiB";
    id crypt=sample[@"encrypted"];
    return [NSString stringWithFormat:@"已用 %.2f / 已分配 %.2f MiB（%.1f%%）\n剩余 %.2f MiB · %@",
        used/1048576.,total/1048576.,100.*used/total,[sample[@"freeBytes"] doubleValue]/1048576.,
        crypt==NSNull.null ? @"加密状态未知":([crypt boolValue] ? @"已加密":@"未加密")];
}
static inline NSString *SFSwapText(void) { return SFSwapDescription(SFSwapSample()); }

static inline NSString *SFRevision(NSDictionary *raw) {
    id r=raw[@"revision"];
    if (![r isKindOfClass:NSString.class]) return @"";
    return [[NSUUID alloc] initWithUUIDString:r].UUIDString ?: @"";
}
static inline BOOL SFFresh(NSDictionary *report) {
    if (![report[@"ts"] isKindOfClass:NSNumber.class] || ![report[@"build"] isEqual:@"RH10"] ||
        ![report[@"result"] isKindOfClass:NSString.class]) return NO;
    NSTimeInterval age=NSDate.date.timeIntervalSince1970-[report[@"ts"] doubleValue];
    return age>=0 && age<=180;
}
static inline NSString *SFTimeLabel(NSNumber *ts) {
    if (![ts isKindOfClass:NSNumber.class]) return @"旧版备份";
    NSDateFormatter *fmt=[NSDateFormatter new];
    fmt.dateFormat=@"MM-dd HH:mm:ss";
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts.doubleValue]];
}
static inline NSString *SFEventText(NSDictionary *report, NSUInteger limit) {
    NSMutableArray *out=[NSMutableArray array];
    NSArray *events=report[@"events"];
    if ([events isKindOfClass:NSArray.class]) for (NSDictionary *r in events) {
        if (out.count>=limit) break;
        if (![r isKindOfClass:NSDictionary.class] || ![r[@"label"] isKindOfClass:NSString.class]) continue;
        [out addObject:[NSString stringWithFormat:@"%@ · %@",SFTimeLabel(r[@"ts"]),r[@"label"]]];
    }
    return out.count ? [out componentsJoinedByString:@"\n"] : @"暂无恢复或异常记录";
}
static inline NSDictionary *SFReadBackup(NSString *path,uid_t owner) {
    NSDictionary *raw=SFRead(path,owner);
    if (!SFConfig(raw) || [raw[@"enabled"] boolValue]) return nil;
    if (raw[@"backupVersion"] && (![raw[@"backupVersion"] isEqual:@1] ||
        ![raw[@"savedAt"] isKindOfClass:NSNumber.class])) return nil;
    return raw;
}
static inline BOOL SFBackup(NSString *path,uid_t owner,NSArray *ids,NSString **reason) {
    NSDictionary *base=SFPanelConfig(ids,NO);
    if (!base || geteuid()!=owner) return SFWriteError(reason,@"无法备份无效名单或用户不匹配",0);
    NSMutableDictionary *copy=[base mutableCopy];
    copy[@"backupVersion"]=@1;
    copy[@"savedAt"]=@((long long)NSDate.date.timeIntervalSince1970);
    if (!SFWriteChecked(path,copy,0600,reason)) return NO;
    if (![SFReadBackup(path,owner) isEqual:copy]) return SFWriteError(reason,@"备份回读失败",0);
    return YES;
}
static inline BOOL SFUpdateList(NSString *path,NSString *undo,uid_t owner,NSArray *ids,BOOL enabled,NSString **reason) {
    NSDictionary *next=SFPanelConfig(ids,enabled);
    if (!next) return SFWriteError(reason,@"选择列表校验失败",0);
    NSDictionary *raw=SFRead(path,owner);
    NSDictionary *old=SFConfig(raw);
    if (!old) {
        struct stat st;
        if (raw || !path.length || !lstat(path.fileSystemRepresentation,&st) || errno!=ENOENT)
            return SFWriteError(reason,@"原配置异常或不可读，已保留原文件，请先核对偏好",0);
    }
    if ([old isEqual:next]) return YES;
    if (old && ![old[@"protect_bids"] isEqual:ids]) {
        if (!SFBackup(undo,owner,old[@"protect_bids"],reason)) return NO;
    }
    return SFSaveSelection(path,owner,ids,enabled,reason);
}
