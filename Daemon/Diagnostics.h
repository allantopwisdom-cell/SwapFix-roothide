// One diagnostic snapshot. No priority writes, history, app names, paths or PIDs
// in the output. This code never contributes to a scheduling decision.
static NSString *SFReason(SFEntry e, BOOL tracked) {
    if (e.state&2) return @"已冻结";
    if (!(e.state&1)) return (e.state&0x40) ? @"未挂起，存在优先级断言" : @"未挂起";
    if (e.state&0x40) return @"存在系统优先级断言";
    if (e.state!=1 && e.state!=5) return @"存在其他状态标志";
    if (tracked && SFEligible(e,YES)) return @"已有本服务记录，当前档位已核对";
    if (e.band!=SFIdle) return @"当前不在空闲档";
    return SFEligible(e,NO) ? @"本次采样符合初筛条件" : @"不符合初筛条件";
}
static NSString *SFDescribe(NSDictionary *config, NSMutableArray *details, NSString **overview) {
    NSDictionary *valid=SFConfig(config);
    if (!valid) return @"未读到有效配置";
    NSArray *ids=valid[@"protect_bids"];
    if (!ids.count) return @"未选择 App";
    probeScans++;
    modes[currentMode].probes++;
    SFEntry rows[65536/sizeof(SFEntry)];
    errno=0;
    int bytes=memctl(1,0,0,rows,sizeof(rows));
    if (bytes<0) return [NSString stringWithFormat:@"读取进程状态失败 errno=%d",errno];
    if (!bytes || bytes>(int)sizeof(rows) || bytes%sizeof(SFEntry))
        return @"进程状态列表为空或格式不符";
    NSMutableDictionary *results=[NSMutableDictionary dictionary];
    NSMutableDictionary *verified=[NSMutableDictionary dictionary];
    pathMiss=infoMiss=0;
    for (size_t i=0;i<(size_t)bytes/sizeof(SFEntry);i++) {
        @autoreleasepool {
            SFEntry e=rows[i];
            if (e.pid<=1) continue;
            NSString *bid=appID(e.pid);
            if (!bid || ![ids containsObject:bid]) continue;
            if (results[bid]) { [verified removeObjectForKey:bid]; results[bid]=@"匹配到多个主进程，结果不确定"; continue; }
            uint64_t identity=uniqueID(e.pid);
            if (!identity) { results[bid]=@"无法核验进程身份"; continue; }
            SFEntry check={0};
            errno=0;
            if (!current(e.pid,&check)) {
                results[bid]=[NSString stringWithFormat:@"无法回读进程状态 errno=%d",errno];
                continue;
            }
            if (!SFUnchanged(e,check,identity,uniqueID(e.pid)) || ![appID(e.pid) isEqual:bid]) {
                results[bid]=@"采样时进程或状态变化，请稍后复查";
                continue;
            }
            verified[bid]=@((e.state&2)!=0);
            NSDictionary *r=leases[@(e.pid).stringValue];
            BOOL tracked=owns(r) && [r[@"bid"] isEqual:bid] && identity==[r[@"id"] unsignedLongLongValue] &&
                e.data==[r[@"data"] unsignedLongLongValue];
            NSString *why=SFReason(e,tracked);
            if (tracked && !SFEligible(e,YES)) why=[@"待复核 · " stringByAppendingString:why];
            if (![valid[@"enabled"] boolValue]) why=[@"保护关闭 · " stringByAppendingString:why];
            else if (journalBlocked || !bootID) why=[@"调整暂停 · " stringByAppendingString:why];
            results[bid]=[NSString stringWithFormat:@"band=%d state=0x%02x %@",e.band,e.state,why];
        }
    }
    NSMutableArray *lines=[NSMutableArray arrayWithObject:
        [NSString stringWithFormat:@"RH10 只读采样 · 保护%@ · 已选 %lu",
            [valid[@"enabled"] boolValue]?@"开启":@"关闭",(unsigned long)ids.count]];
    NSUInteger frozen=0;
    for (NSNumber *v in verified.allValues) if (v.boolValue) frozen++;
    NSString *summary=[NSString stringWithFormat:@"已核验 %lu / %lu · 其中冻结 %lu · 未核验 %lu",
        (unsigned long)verified.count,(unsigned long)ids.count,(unsigned long)frozen,(unsigned long)(ids.count-verified.count)];
    if (overview) *overview=summary;
    [lines addObject:summary];
    NSUInteger index=0;
    for (NSString *bid in ids) {
        NSString *result=results[bid] ?: @"未匹配到主程序（可能未运行或无法识别）";
        result=[result stringByAppendingFormat:@"\n%@",activityLine(bid)];
        [details addObject:result];
        [lines addObject:[NSString stringWithFormat:@"#%lu %@",(unsigned long)++index,result]];
    }
    if (results.count<ids.count && (pathMiss || infoMiss))
        [lines addObject:[NSString stringWithFormat:@"全表读取不完整，路径失败 %u，应用信息失败 %u。无法归因到指定 App。",pathMiss,infoMiss]];
    [lines addObject:activityTotals()];
    return [lines componentsJoinedByString:@"\n"];
}

#ifdef SF_HOST_TEST
static NSString *SFSnapshot(NSDictionary *config) { return SFDescribe(config,nil,NULL); }
#endif
static NSDictionary *snapshotPayload(NSDictionary *raw) {
    NSMutableArray *items=[NSMutableArray array];
    NSString *overview=nil;
    NSString *text=SFDescribe(raw,items,&overview);
    BOOL scanFailed=[SFConfig(raw)[@"protect_bids"] count]>0 && overview==nil;
    return @{@"scanFailed":scanFailed ? @YES:@NO,@"text":text,@"overview":overview ?: @"",@"activity":activityTotals(),@"items":items,@"revision":SFRevision(raw),
             @"generation":NSUUID.UUID.UUIDString,@"build":@"RH10"};
}
