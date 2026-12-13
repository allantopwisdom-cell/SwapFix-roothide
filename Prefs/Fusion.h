#pragma once
#import "../Inspect.h"
@interface SFFusionPanel : UITableViewController
@property(nonatomic,copy) NSDictionary *report;
@property(nonatomic,copy) NSString *legacy;
@property(nonatomic,copy) NSArray *rows;
@end

@implementation SFFusionPanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"融合监测";
    UIBarButtonItem *share=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
        target:self action:@selector(shareReport:)];
    share.accessibilityLabel=@"分享匿名报告";
    UIBarButtonItem *reload=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
        target:self action:@selector(refreshData)];
    self.navigationItem.rightBarButtonItems=@[share,reload];
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=74;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshData];
}
- (void)refreshData {
    self.report=SFLocalReport();
    NSString *reason=nil;
    NSDictionary *old=SFLegacyLocal(&reason);
    self.legacy=old ? SFOldText(old) : (reason ?: @"无原版偏好");
    NSDictionary *trend=self.report[@"swapHistory"];
    self.rows=trend==(id)NSNull.null ? @[] : [trend[@"samples"] reverseObjectEnumerator].allObjects;
    [self.tableView reloadData];
}
- (void)shareReport:(UIBarButtonItem *)sender {
    NSData *data=[NSJSONSerialization dataWithJSONObject:self.report
        options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
    NSString *json=data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:nil;
    if (!json.length) { SFAlert(self,@"无法生成报告。"); return; }
    UIActivityViewController *vc=[[UIActivityViewController alloc] initWithActivityItems:@[json] applicationActivities:nil];
    vc.popoverPresentationController.barButtonItem=sender;
    [self presentViewController:vc animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 3; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section==0) return 5;
    return section==1 ? 1 : (NSInteger)self.rows.count+1;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return @[@"当前系统读数",@"原版偏好对照",@"本次服务 · 最近 12 份回执"][section];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return @[@"CPU 时间仅统计服务自身，不能换算耗电量。右上角刷新当前读数。分享只导出本页采样的匿名 JSON，不含名单、旧偏好或原始日志。",
             @"只读显示，不应用旧容量或开关。需要迁移时，请返回首页导入名单。",
             @"时间从服务启动算起。分配变化只统计相邻有效回执，可能遗漏期间的变化。冻结标志无法说明单个 App 的换出量。"][section];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle=UITableViewCellSelectionStyleNone;
    cell.textLabel.numberOfLines=0; cell.detailTextLabel.numberOfLines=0;
    cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;
    cell.textLabel.adjustsFontForContentSizeCategory=YES;
    cell.detailTextLabel.adjustsFontForContentSizeCategory=YES;
    NSInteger r=index.row;
    if (index.section==0) {
        cell.textLabel.text=@[@"Swap 容量",@"空间回收",@"整 App 换出",@"设备与服务",@"运行开销与恢复统计"][r];
        if (!r) cell.detailTextLabel.text=SFSwapDescription(self.report[@"swap"]==NSNull.null ? nil:self.report[@"swap"]);
        if (r==1) cell.detailTextLabel.text=@"由系统管理 · 未禁止回收";
        if (r==2) {
            id whole=self.report[@"swapAllApps"];
            cell.detailTextLabel.text=whole==NSNull.null ? @"状态未知" : [whole boolValue]?@"系统已开启":@"系统已关闭";
        }
        if (r==3) cell.detailTextLabel.text=SFReportSummary(self.report);
        if (r==4) cell.detailTextLabel.text=SFRuntimeText(self.report[@"runtime"]);
    } else if (index.section==1) {
        cell.textLabel.text=@"0.7.1 / 2.1.6";
        cell.detailTextLabel.text=self.legacy;
    } else if (!r) {
        cell.textLabel.text=@"分配量变化";
        cell.detailTextLabel.text=SFTrendText(self.report[@"swapHistory"]);
    } else {
        NSDictionary *v=self.rows[r-1];
        cell.textLabel.text=[NSString stringWithFormat:@"启动后 %@ 秒",v[@"elapsedSec"]];
        cell.detailTextLabel.text=SFObservationText(v);
    }
    return cell;
}
@end
