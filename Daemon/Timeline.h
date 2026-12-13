// Diagnostics only. No new process lookups or timers. An observation never
// grants permission to change a priority or to restore an old record.
typedef struct {
    unsigned long long cycles,scans,probes,writes;
    double elapsed;
} SFModeStats;
static SFModeStats modes[2];
static int currentMode;
static BOOL hasMode,priorValid;
static NSTimeInterval modeSince;
static NSNumber *offRead,*offSave;
static NSString *reviewContext;
static NSMutableDictionary<NSString *,NSMutableDictionary *> *liveTraces;
static NSNumber *wallSecond(void) {
#ifdef SF_HOST_TEST
    return @((long long)(1700000000+testClock));
#else
    return @((long long)time(NULL));
#endif
}
static void enterMode(NSDictionary *config,NSDictionary *raw) {
    double now=tick();
    BOOL on=[config[@"enabled"] boolValue];
    BOOL closed=hasMode && priorValid && currentMode && config && !on;
    if (hasMode) modes[currentMode].elapsed+=MAX(0.,now-modeSince);
    currentMode=on ? 1:0;
    modeSince=now;
    modes[currentMode].cycles++;
    hasMode=YES;
    priorValid=config!=nil;
    if (!config || on) offRead=offSave=nil;
    if (closed) {
        offRead=wallSecond();
        id saved=raw[@"savedAt"];
        offSave=[saved isKindOfClass:NSNumber.class] && [saved longLongValue]>0 &&
            [saved longLongValue]<=offRead.longLongValue &&
            offRead.longLongValue-[saved longLongValue]<86400 ? @([saved longLongValue]) : nil;
    }
    // A previous review may have released the record while protection
    // was still enabled. Attach the next observed close just once.
    if (closed) for (NSDictionary *m in appStats.allValues) {
        NSMutableDictionary *trace=m[@"trace"];
        if (trace[@"changed"] && !trace[@"read"]) {
            trace[@"read"]=offRead;
            trace[@"save"]=offSave;
        }
    }
    reviewContext=!config ? @"配置无效" : on ? @"保护开启时" :
        closed ? @"读到关闭开关时" : @"保护关闭时";
}
static NSString *modeText(int mode) {
    SFModeStats n=modes[mode];
    double elapsed=n.elapsed+((hasMode && currentMode==mode)?MAX(0.,tick()-modeSince):0.);
    return [NSString stringWithFormat:@"%@ %.0f 秒 · 周期 %llu · 策略扫描 %llu\n诊断 %llu · 状态写入 %llu",
        mode?@"开启":@"关闭",elapsed,n.cycles,n.scans,n.probes,n.writes];
}
static void addBand(NSMutableDictionary *trace,int band,NSString *kind) {
    NSMutableArray *samples=trace[@"samples"];
    [samples addObject:@{@"ts":wallSecond(),@"band":@(band),@"kind":kind}];
    if (samples.count>5) [samples removeObjectAtIndex:0];
}
static NSMutableDictionary *newTrace(NSString *key,NSString *bid) {
    if (!liveTraces) liveTraces=[NSMutableDictionary dictionary];
    NSMutableDictionary *t=[NSMutableDictionary dictionary];
    t[@"samples"]=[NSMutableArray array];
    liveTraces[key]=t;
    appStats[bid][@"trace"]=t;
    return t;
}
static void startTrace(NSString *key,NSString *bid,int original) {
    NSMutableDictionary *t=newTrace(key,bid);
    t[@"original"]=@(original);
    t[@"begin"]=@(tick());
    t[@"lastMatch"]=wallSecond();
    t[@"matchOffset"]=@0;
    addBand(t,SFBackground,@"调整回读");
}
static void observeBand(NSString *key,NSDictionary *record,int actual,BOOL matches) {
    NSString *bid=record[@"bid"];
    NSMutableDictionary *t=liveTraces[key] ?: newTrace(key,bid);
    appStats[bid][@"trace"]=t;
    if (t[@"changed"]) return; // a failed journal commit may lead to another review
    NSNumber *at=wallSecond();
    double elapsed=t[@"begin"] ? MAX(0.,tick()-[t[@"begin"] doubleValue]) : 0.;
    addBand(t,actual,matches?@"复核":@"变化");
    if (matches) {
        t[@"lastMatch"]=at;
        if (t[@"begin"]) t[@"matchOffset"]=@(elapsed);
    } else {
        t[@"changed"]=at;
        if (t[@"begin"]) t[@"changeOffset"]=@(elapsed);
    }
    t[@"context"]=reviewContext ?: @"复核时";
    t[@"read"]=offRead;
    t[@"save"]=offSave;
}
// Only log the last recovery check. This is separate from the most recent
// matching sample and survives a later handoff when the priority changes.
static void recoveryNote(NSString *key,NSDictionary *r,NSString *reason,int err) {
    NSMutableDictionary *t=liveTraces[key] ?: newTrace(key,r[@"bid"]);
    blockedTotal++;
    t[@"decision"]=err ? [NSString stringWithFormat:@"%@ (errno %d)",reason,err] : reason;
    t[@"decisionAt"]=wallSecond();
    t[@"decisionCount"]=@([t[@"decisionCount"] unsignedLongLongValue]+1);
}
static NSString *stateReason(uint32_t state) {
    NSString *why=(state&2)?@"已冻结":(state&0x40)?@"存在系统优先级断言":
        !(state&1)?@"未挂起":@"存在其他状态标志";
    return [NSString stringWithFormat:@"暂缓恢复 · %@ (state=0x%02x)",why,state];
}
static void noteRestored(NSString *key) {
    NSMutableDictionary *t=liveTraces[key];
    if (t) addBand(t,SFIdle,@"恢复回读");
}
static void finishTrace(NSString *key,NSString *bid,NSString *label) {
    NSMutableDictionary *m=appStats[bid];
    if (m && label) m[@"lastOutcome"]=[NSString stringWithFormat:@"%@ · %@",
        SFTimeLabel(wallSecond()),label];
    [liveTraces removeObjectForKey:key];
}
static NSString *traceText(NSDictionary *t) {
    NSMutableArray *lines=[NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"原档 %@ · 目标 %d",t[@"original"] ?: @"未知",SFBackground]];
    for (NSDictionary *row in t[@"samples"])
        [lines addObject:[NSString stringWithFormat:@"%@ %@ %@",SFTimeLabel(row[@"ts"]),row[@"kind"],row[@"band"]]];
    if (t[@"lastMatch"]) [lines addObject:[@"最后匹配 " stringByAppendingString:SFTimeLabel(t[@"lastMatch"])]];
    if (t[@"begin"] && t[@"matchOffset"])
        [lines addObject:[NSString stringWithFormat:@"调整到最后匹配 %.1f 秒（采样跨度）",[t[@"matchOffset"] doubleValue]]];
    if (t[@"decision"]) [lines addObject:[NSString stringWithFormat:@"最近一次恢复受阻 %@ · %@ · 累计 %@ 次",
        SFTimeLabel(t[@"decisionAt"]),t[@"decision"],t[@"decisionCount"]]];
    if (t[@"save"]) [lines addObject:[@"关闭配置保存时间 " stringByAppendingString:SFTimeLabel(t[@"save"])]];
    if (t[@"read"]) [lines addObject:[@"服务读到关闭 " stringByAppendingString:SFTimeLabel(t[@"read"])]];
    if (t[@"changed"]) {
        [lines addObject:[NSString stringWithFormat:@"%@首次发现变化 %@",t[@"context"],SFTimeLabel(t[@"changed"])]];
        if (t[@"matchOffset"] && t[@"changeOffset"])
            [lines addObject:[NSString stringWithFormat:@"调整后 %.1f 秒仍匹配，%.1f 秒发现变化",
                [t[@"matchOffset"] doubleValue],[t[@"changeOffset"] doubleValue]]];
    }
    return [lines componentsJoinedByString:@"\n"];
}
