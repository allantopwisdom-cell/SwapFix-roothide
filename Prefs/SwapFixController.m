// SwapFix 0.7.1 by gavin. UIKit child avoids depending on PSListController ivar offsets.
#import "Panel.h"
#import "Fusion.h"
@interface PSViewController : UIViewController
@end
@interface SFPanel : UITableViewController
@property(nonatomic,strong) NSTimer *refreshTimer;
@property(nonatomic,copy) NSDictionary *legacy;
@property(nonatomic,copy) NSString *legacyNote;
@property(nonatomic,copy) NSArray *ids;
@property(nonatomic,copy) NSArray *results;
@property(nonatomic,copy) NSString *sampleNote;
@property(nonatomic) BOOL checking;
@property(nonatomic) NSUInteger sequence;
@end
@interface SwapFixController : PSViewController
@end
@implementation SwapFixController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"SwapFix RH10";
    SFPanel *panel=[[SFPanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self addChildViewController:panel];
    panel.view.frame=self.view.bounds;
    panel.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:panel.view];
    [panel didMoveToParentViewController:self];
}
@end
static NSString *serviceText(void) {
    NSDictionary *s=SFRead(SFStatusPath,0);
    if (![s[@"ts"] isKindOfClass:NSNumber.class] || ![s[@"result"] isKindOfClass:NSString.class]) return @"暂无服务回执，请检查安装结果";
    if (![s[@"build"] isEqual:@"RH10"]) return @"等待 RH10 服务回执";
    NSString *issue=SFReceiptProblem(s,SFRead(SFConfigPath,501));
    if (issue && (!SFFresh(s) || !SFCountsValid(s))) return issue;
    NSTimeInterval age=NSDate.date.timeIntervalSince1970-[s[@"ts"] doubleValue];
    return [NSString stringWithFormat:@"%@\n已读取 %@ 个 · 已确认 %@ 个 · 待复核 %@ 个\n%.0f 秒前%@",
        issue ?: s[@"result"],s[@"selected"] ?: @"—",s[@"confirmed"],s[@"pending"],age,
        [s[@"error"] intValue] ? [NSString stringWithFormat:@"\n系统返回错误 %@",s[@"error"]] : @""];
}
@implementation SFPanel
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.sequence++;
    self.checking=NO;
    self.results=nil;
    self.sampleNote=nil;
    self.ids=SFSettings()[@"protect_bids"];
    NSString *reason=nil;
    self.legacy=SFTarget()?SFLegacyLocal(&reason):nil;
    self.legacyNote=reason ?: SFOldText(self.legacy);
    [self.tableView reloadData];
    [self.refreshTimer invalidate];
    __weak typeof(self) weakSelf=self;
    self.refreshTimer=[NSTimer scheduledTimerWithTimeInterval:10 repeats:YES block:^(NSTimer *timer) {
        SFPanel *panel=weakSelf;
        if (!panel) { [timer invalidate]; return; }
        if (panel.view.window && UIApplication.sharedApplication.applicationState==UIApplicationStateActive &&
            !panel.tableView.dragging && !panel.tableView.decelerating)
            [panel.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    }];
    self.refreshTimer.tolerance=2;
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.sequence++;
    [self.refreshTimer invalidate];
    self.refreshTimer=nil;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return SFTarget()?4:1; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section==0) return 6;
    if (section==1) return 2;
    if (section==2) return 1+self.ids.count;
    return 4;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return @[@"虚拟内存 · 系统实测",@"后台保护",@"逐项检查与档位时间线",@"名单备份、恢复与导入"][section];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return @[@"恢复记录使用调整当时的名单序号。Swap 分配量随负载变化，本版不扩容或强制换出。",
             @"仅尝试调整已选且挂起的空闲主程序。系统仍可终止它们。",
             @"点击读取后显示最近 5 次档位记录。采样间隔内的变化时间未知。冷却排除按 App 计数。服务重启或移出名单会清除对应统计。",
             @"原版 0.7.1 和 2.1.6 共用偏好格式。只导入所选 App，旧容量及换出目标仅供对照。恢复或导入后保护关闭。\nSwapFix 0.7.1 RH10 · 原作 Gavin小明 · 免费，禁止收费"][section];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.detailTextLabel.numberOfLines=0;
    cell.textLabel.numberOfLines=0;
    cell.selectionStyle=UITableViewCellSelectionStyleNone;
    NSInteger r=index.row;
    if (index.section==0) {
        cell.textLabel.text=@[@"Swap",@"整 App 换出",@"服务回执",@"最近恢复与异常",@"设备与服务自检",@"融合监测与报告"][r];
        if (!r) cell.detailTextLabel.text=SFSwapText();
        if (r==1) cell.detailTextLabel.text=SFWholeReadout();
        if (r==2) cell.detailTextLabel.text=SFTarget()?serviceText():@"仅支持 iPhone15,3 · 20F66";
        if (r==5) {
            cell.detailTextLabel.text=@"原版目标对照 · 分配趋势 · 分享匿名 JSON";
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
            cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        }
        if (r==4) {
            cell.detailTextLabel.text=@"按需读取 · 不更改配置";
            cell.textLabel.textColor=UIColor.systemBlueColor;
            cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        }
        if (r==3) {
            NSDictionary *s=SFRead(SFStatusPath,0);
            cell.detailTextLabel.text=SFFresh(s)?SFEventText(s,3):@"等待 RH10 回执";
        }
    } else if (index.section==1) {
        if (!r) {
            cell.textLabel.text=@"允许调整优先级";
            UISwitch *sw=[UISwitch new];
            sw.on=[SFSettings()[@"enabled"] boolValue];
            sw.enabled=self.ids.count>0;
            [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView=sw;
        } else {
            cell.textLabel.text=[NSString stringWithFormat:@"选择保护 App（%lu / 3）",(unsigned long)self.ids.count];
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
            cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        }
    } else if (index.section==2) {
        if (r==0) {
            cell.textLabel.text=self.checking?@"正在检查…":@"读取当前状态";
            cell.detailTextLabel.text=self.ids.count ? self.sampleNote : @"请先选择 App";
            cell.textLabel.textColor=(self.ids.count && !self.checking)?UIColor.systemBlueColor:UIColor.secondaryLabelColor;
            cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        } else if ((NSUInteger)r<=self.ids.count) {
            cell.textLabel.text=[NSString stringWithFormat:@"#%ld  %@",(long)r,self.ids[r-1]];
            cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
            cell.detailTextLabel.text=(NSUInteger)r<=self.results.count?self.results[r-1]:@"尚未采样";
        }
    } else {
        cell.textLabel.text=@[@"备份当前名单",@"恢复手动备份",@"恢复上一次名单",@"预览并导入原版名单"][r];
        if (r==3) {
            cell.detailTextLabel.text=self.legacyNote;
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
        } else if (r) {
            NSDictionary *raw=SFReadBackup(r==1?SFBackupPath:SFUndoPath,501);
            cell.detailTextLabel.text=raw ? [NSString stringWithFormat:@"%@ · %lu 个 App",SFTimeLabel(raw[@"savedAt"]),(unsigned long)[raw[@"protect_bids"] count]] : @"暂无有效备份";
        }
        cell.textLabel.textColor=UIColor.systemBlueColor;
        cell.selectionStyle=UITableViewCellSelectionStyleDefault;
    }
    return cell;
}
- (void)resetSample {
    self.sequence++;
    self.checking=NO;
    self.results=nil;
    self.sampleNote=nil;
}
- (void)toggle:(UISwitch *)sw {
    if (!SFSave(self,self.ids,sw.on)) { sw.on=!sw.on; return; }
    [self resetSample];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)sample {
    if (self.checking || !self.ids.count) return;
    [self resetSample];
    self.checking=YES;
    NSUInteger seq=self.sequence;
    NSArray *ids=self.ids;
    NSString *revision=SFRevision(SFRead(SFConfigPath,501));
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
    __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSString *old=SFRead(SFProbeFile,0)[@"generation"];
        NSString *note=@"5 秒内未收到回执，请稍后重试";
        NSArray *items=nil;
        if (notify_post(SFProbeEvent)!=NOTIFY_STATUS_OK) note=@"采样通知发送失败";
        else for (int i=0;i<25;i++) {
            usleep(200000);
            NSDictionary *r=SFRead(SFProbeFile,0);
            if (![r[@"build"] isEqual:@"RH10"] || !r[@"generation"] || [old isEqual:r[@"generation"]]) continue;
            NSDictionary *now=SFRead(SFConfigPath,501);
            if (![revision isEqual:r[@"revision"]] || ![revision isEqual:SFRevision(now)] ||
                ![SFConfig(now)[@"protect_bids"] isEqual:ids]) {
                note=@"名单已变化，请重新打开页面"; break;
            }
            NSArray *rows=r[@"items"];
            if (![rows isKindOfClass:NSArray.class] || rows.count!=ids.count) {
                note=r[@"text"] ?: @"诊断数据不完整"; break;
            }
            BOOL valid=YES;
            for (id line in rows) if (![line isKindOfClass:NSString.class]) valid=NO;
            if (valid) {
                items=rows;
                note=[@"采样时间 " stringByAppendingString:SFTimeLabel(@((long long)NSDate.date.timeIntervalSince1970))];
                if ([r[@"overview"] isKindOfClass:NSString.class])
                    note=[note stringByAppendingFormat:@"\n%@",r[@"overview"]];
                if ([r[@"activity"] isKindOfClass:NSString.class])
                    note=[note stringByAppendingFormat:@"\n%@",r[@"activity"]];
            } else note=@"诊断格式异常";
            break;
        }
        dispatch_async(dispatch_get_main_queue(),^{
            SFPanel *panel=weakSelf;
            if (!panel || panel.sequence!=seq) return;
            panel.results=items;
            panel.sampleNote=note;
            panel.checking=NO;
            [panel.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
        });
    });
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if (index.section==0 && index.row==5) {
        [self.navigationController pushViewController:[[SFFusionPanel alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
        return;
    }
    if (index.section==0 && index.row==4) {
        NSDictionary *r=SFLocalReport();
        NSMutableString *text=[SFReportSummary(r) mutableCopy];
        NSArray *labels=@[@"私有与共享页比例",@"App 空闲延迟",@"系统进程空闲延迟",@"冻结页上限",@"冻结页下限",
                          @"冻结进程上限",@"每日降档上限",@"冻结候选档上限",@"冻结进程下限"];
        [text appendString:@"\n\n系统原始读数"];
        NSUInteger i=0;
        for (NSString *key in SFGuideFields()) {
            id v=r[@"memorystatus"][key];
            [text appendFormat:@"\n%@  %@",labels[i++],v==NSNull.null?@"未知":v];
        }
        SFAlert(self,text);
        return;
    }
    if (index.section==1 && index.row==1)
        [self.navigationController pushViewController:[[SwapFixAppPicker alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
    if (index.section==2 && !index.row) [self sample];
    if (index.section!=3) return;
    if (index.row==3) {
        if (![self.legacy[@"ids"] count]) { SFAlert(self,self.legacyNote); return; }
        if ([SFSettings()[@"enabled"] boolValue]) { SFAlert(self,@"请先关闭后台保护，再导入名单。"); return; }
        SwapFixAppPicker *picker=[[SwapFixAppPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];
        picker.legacyPreview=self.legacy;
        [self.navigationController pushViewController:picker animated:YES];
        return;
    }
    BOOL restore=index.row!=0;
    NSString *path=index.row==2?SFUndoPath:SFBackupPath;
    NSDictionary *d=restore?SFReadBackup(path,501):SFConfig(SFRead(SFConfigPath,501));
    if (!d) { SFAlert(self,restore?@"没有有效的备份。":@"请先选择 App。"); return; }
    NSArray *ids=d[@"protect_bids"];
    NSString *preview=ids.count ? [ids componentsJoinedByString:@"\n"] : @"空名单，将清空选择";
    UIAlertController *a=[UIAlertController alertControllerWithTitle:restore?@"恢复名单并关闭保护？":@"覆盖手动备份？" message:preview preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        if (restore) {
            if (SFSave(self,ids,NO)) {
                [self resetSample];
                self.ids=SFSettings()[@"protect_bids"];
                [self.tableView reloadData];
            }
        } else {
            NSString *reason=nil;
            BOOL ok=SFBackup(SFBackupPath,501,ids,&reason);
            [self.tableView reloadData];
            SFAlert(self,ok ? @"已保存并回读手动备份。" : reason);
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
