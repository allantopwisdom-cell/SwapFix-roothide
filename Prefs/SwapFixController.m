// SwapFix 0.7.1 by gavin. UIKit child avoids depending on PSListController ivar offsets.
#import "Panel.h"
@interface PSViewController : UIViewController
@end
@interface SFPanel : UITableViewController
@property(nonatomic,strong) NSTimer *refreshTimer;
@end
@interface SwapFixController : PSViewController
@end
@implementation SwapFixController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"SwapFix RH2";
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
    NSTimeInterval age=NSDate.date.timeIntervalSince1970-[s[@"ts"] doubleValue];
    if (age<0 || age>90) return @"回执已过期，服务状态未知";
    return [NSString stringWithFormat:@"%@\n已读取 %@ 个 · 已确认 %@ 个 · 待复核 %@ 个\n%.0f 秒前%@",
        s[@"result"],s[@"selected"] ?: @"—",s[@"confirmed"],s[@"pending"],age,
        [s[@"error"] intValue] ? [NSString stringWithFormat:@"\n系统返回错误 %@",s[@"error"]] : @""];
}
@implementation SFPanel
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
    [self.refreshTimer invalidate];
    __weak typeof(self) weakSelf=self;
    self.refreshTimer=[NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
        SFPanel *panel=weakSelf;
        if (!panel) { [timer invalidate]; return; }
        if (panel.view.window && UIApplication.sharedApplication.applicationState==UIApplicationStateActive &&
            !panel.tableView.dragging && !panel.tableView.decelerating)
            [panel.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    }];
    self.refreshTimer.tolerance=1;
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.refreshTimer invalidate];
    self.refreshTimer=nil;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return SFTarget()?3:1; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section==0?3:2; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return @[@"系统实测",@"后台保护测试",@"配置管理"][section];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return @[@"已分配量会随负载变化。本版不扩容、不禁止回收、不强制整 App 换出。",
             @"只尝试提高已选且挂起的空闲 App 的优先级。系统仍可终止它们。与其他内存调度插件同时使用可能发生冲突。",
             @"本地备份只包含选择列表。恢复会先关闭保护。\nSwapFix 0.7.1 RH2 · 原作 Gavin小明 · 免费，禁止收费"][section];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.detailTextLabel.numberOfLines=0;
    cell.selectionStyle=UITableViewCellSelectionStyleNone;
    NSInteger r=index.row;
    if (index.section==0) {
        cell.textLabel.text=@[@"Swap",@"整 App 换出",@"服务回执"][r];
        if (!r) cell.detailTextLabel.text=SFSwapText();
        if (r==1) {
            uint32_t v=0; size_t n=sizeof(v);
            cell.detailTextLabel.text=(sysctlbyname("kern.memorystatus_swap_all_apps",&v,&n,NULL,0)||n!=sizeof(v)||v>1) ? @"系统未提供有效数值" : (v ? @"系统已开启" : @"系统已关闭");
        }
        if (r==2) cell.detailTextLabel.text=SFTarget()?serviceText():@"仅支持 iPhone15,3 · 20F66";
    } else if (index.section==1) {
        NSDictionary *p=SFSettings();
        NSArray *ids=p[@"protect_bids"];
        if (!r) {
            cell.textLabel.text=@"允许调整优先级";
            UISwitch *sw=[UISwitch new];
            sw.on=[p[@"enabled"] boolValue];
            sw.enabled=ids.count>0;
            [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView=sw;
        } else {
            cell.textLabel.text=[NSString stringWithFormat:@"选择 App（%lu / 3）",(unsigned long)ids.count];
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
            cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        }
    } else {
        cell.textLabel.text=r?@"恢复选择并关闭保护":@"备份当前选择";
        cell.textLabel.textColor=UIColor.systemBlueColor;
        cell.selectionStyle=UITableViewCellSelectionStyleDefault;
    }
    return cell;
}
- (void)toggle:(UISwitch *)sw {
    if (!SFSave(self,SFSettings()[@"protect_bids"],sw.on)) sw.on=!sw.on;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if (index.section==1 && index.row==1)
        [self.navigationController pushViewController:[[SwapFixAppPicker alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
    if (index.section!=2) return;
    BOOL restore=index.row==1;
    NSDictionary *d=SFConfig(SFRead(restore?SFBackupPath:SFConfigPath,501));
    if (!d) { SFAlert(self,restore?@"没有有效的备份。":@"请先选择 App，确认配置已保存。"); return; }
    UIAlertController *a=[UIAlertController alertControllerWithTitle:restore?@"覆盖当前选择并关闭保护？":@"覆盖本地备份？" message:[d[@"protect_bids"] componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        if (restore) {
            if (SFSave(self,d[@"protect_bids"],NO)) [self.tableView reloadData];
        } else {
            NSString *reason=nil;
            BOOL ok=SFSaveSelection(SFBackupPath,501,d[@"protect_bids"],NO,&reason);
            SFAlert(self,ok ? @"已保存并回读本地备份。" : reason);
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
