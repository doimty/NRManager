#import "NRMRootListController.h"
#import "NRMCells.h"

#import "../Shared/NRMPaths.h"
#import "../Shared/NRMServing.h"

NSString *NRMLocalized(NSString *key) {
    NSBundle *bundle = [NSBundle bundleForClass:NRMRootListController.class];
    NSString *value = [bundle localizedStringForKey:key value:@"\x01" table:@"NRManagerPrefs"];
    if (![value isEqualToString:@"\x01"]) {
        return value;
    }
    NSString *english = [bundle pathForResource:@"en" ofType:@"lproj"];
    return english ? [[NSBundle bundleWithPath:english] localizedStringForKey:key value:key table:@"NRManagerPrefs"] : key;
}

static NSString *const NRMSectionHeader = @"header";
static NSString *const NRMSectionSIM = @"sim";
static NSString *const NRMSectionStatus = @"status";
static NSString *const NRMSectionBanner = @"banner";
static NSString *const NRMSectionNR = @"nr";
static NSString *const NRMSectionLTE = @"lte";
static NSString *const NRMSectionAction = @"action";
static NSString *const NRMSectionAbout = @"about";

static void NRMStateChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                    const void *object, CFDictionaryRef userInfo);

@interface NRMRootListController ()
@property (nonatomic, copy) NSArray<NRMSIM *> *sims;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, strong) NSMutableSet<NSString *> *justApplied;
@property (nonatomic, assign) BOOL loaded;
@property (nonatomic, copy, nullable) NSString *loadError;
@property (nonatomic, copy) NSArray<NSDictionary *> *servingSamples;
@property (nonatomic, copy, nullable) NSString *preferredUUID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary *> *drafts; // uuid -> {nr, lte} sets
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *watching;          // uuid -> elapsed s
@property (nonatomic, copy, nullable) NSString *transientMessage;
@property (nonatomic, strong, nullable) UIColor *transientColor;
@property (nonatomic, strong) NSTimer *servingTimer;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, strong) NSUserDefaults *uiDefaults;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *collapsed; // kind -> folded
@property (nonatomic, assign) CGFloat measuredWidth;      // contentView width cells really laid out at
@property (nonatomic, assign) CGFloat measuredTableWidth; // table width at that time
@property (nonatomic, assign) CGFloat heightWidth;        // width the current row heights were computed for
@property (nonatomic, assign) BOOL heightUpdatePending;
@end

@implementation NRMRootListController

#pragma mark Specifiers

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specifiers = [NSMutableArray array];
        NSArray *sections = @[
            @[ NRMSectionSIM, NRMSIMSelectorCell.class ],
            @[ NRMSectionStatus, NRMStatusCell.class ],
            @[ NRMSectionBanner, NRMBannerCell.class ],
            @[ NRMSectionNR, NRMBandGridCell.class ],
            @[ NRMSectionLTE, NRMBandGridCell.class ],
            @[ NRMSectionAction, NRMActionCell.class ],
            @[ NRMSectionAbout, NRMAboutCell.class ],
        ];
        for (NSArray *section in sections) {
            PSSpecifier *group = [PSSpecifier emptyGroupSpecifier];
            [group setProperty:[section[0] stringByAppendingString:@"-group"] forKey:@"id"];
            [specifiers addObject:group];
            PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:@""
                                                              target:self
                                                                 set:NULL
                                                                 get:NULL
                                                              detail:Nil
                                                                cell:PSStaticTextCell
                                                                edit:Nil];
            [row setProperty:section[0] forKey:@"id"];
            [row setProperty:section[1] forKey:@"cellClass"];
            [row setProperty:@YES forKey:@"enabled"];
            [specifiers addObject:row];
        }
        _specifiers = specifiers;
    }
    return _specifiers;
}

static Class NRMCellClassForKind(NSString *kind) {
    if ([kind isEqual:NRMSectionHeader]) return NRMHeaderCell.class;
    if ([kind isEqual:NRMSectionSIM]) return NRMSIMSelectorCell.class;
    if ([kind isEqual:NRMSectionStatus]) return NRMStatusCell.class;
    if ([kind isEqual:NRMSectionBanner]) return NRMBannerCell.class;
    if ([kind isEqual:NRMSectionNR] || [kind isEqual:NRMSectionLTE]) return NRMBandGridCell.class;
    if ([kind isEqual:NRMSectionAction]) return NRMActionCell.class;
    if ([kind isEqual:NRMSectionAbout]) return NRMAboutCell.class;
    return Nil;
}

- (NSString *)sectionKindAtIndex:(NSInteger)section {
    NSArray *kinds = @[ NRMSectionHeader, NRMSectionSIM, NRMSectionStatus, NRMSectionBanner,
                        NRMSectionNR, NRMSectionLTE, NRMSectionAction, NRMSectionAbout ];
    return section >= 0 && section < (NSInteger)kinds.count ? kinds[section] : nil;
}

#pragma mark Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"NR Manager";
    // Large system title that folds into the bar on scroll (replaces the old
    // header card, which repeated the name).
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    self.drafts = [NSMutableDictionary dictionary];
    self.watching = [NSMutableDictionary dictionary];
    self.servingSamples = @[];
    self.sims = @[];
    [self loadFoldState];
    UITableView *table = self.table;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.backgroundColor = UIColor.systemGroupedBackgroundColor;
    [self installBackdrop];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(servingUpdated:)
        name:NRMServingDidUpdateNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(foreground:)
        name:UIApplicationWillEnterForegroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contentSizeChanged:)
        name:UIContentSizeCategoryDidChangeNotification object:nil];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
        NRMStateChangedCallback, (__bridge CFStringRef)NRMStateDidChangeNotification, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    self.observing = YES;
    [self reloadModel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self installBackdrop];
    [self startServingTimer];
}

/// Soft gradient behind the frosted cards. Controller-level only; cells never
/// touch backgrounds during layout.
- (void)installBackdrop {
    UITableView *table = self.table;
    if ([table.backgroundView isKindOfClass:NRMBackdropView.class]) return;
    table.backgroundView = [NRMBackdropView new];
}

- (void)contentSizeChanged:(NSNotification *)notification {
    if (self.isViewLoaded) [self.table reloadData];
}

#pragma mark Fold state (bundle user defaults, not the engine state file)

- (void)loadFoldState {
    NSString *suite = [NSBundle bundleForClass:self.class].bundleIdentifier ?: @"com.doimty.nrmanager.prefs";
    self.uiDefaults = [[NSUserDefaults alloc] initWithSuiteName:suite] ?: NSUserDefaults.standardUserDefaults;
    self.collapsed = [NSMutableDictionary dictionary];
    // LTE is the risky one, so it starts folded; About is reference material.
    NSDictionary *defaults = @{ NRMSectionNR: @NO, NRMSectionLTE: @YES, NRMSectionAbout: @YES };
    for (NSString *kind in defaults) {
        id stored = [self.uiDefaults objectForKey:[@"collapsed." stringByAppendingString:kind]];
        self.collapsed[kind] = [stored isKindOfClass:NSNumber.class] ? stored : defaults[kind];
    }
}

- (BOOL)isSectionCollapsed:(NSString *)kind {
    return [self.collapsed[kind] boolValue];
}

- (void)toggleSectionCollapsed:(NSString *)kind {
    if (!self.collapsed[kind]) return;
    BOOL folded = ![self.collapsed[kind] boolValue];
    self.collapsed[kind] = @(folded);
    [self.uiDefaults setBool:folded forKey:[@"collapsed." stringByAppendingString:kind]];
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    [self updateRowHeightsAnimated:YES];
}

/// Re-reads row heights in place: no reloadData, no cell rebuild, no flicker.
- (void)updateRowHeightsAnimated:(BOOL)animated {
    if (!self.isViewLoaded) return;
    UITableView *table = self.table;
    if (animated && table.window) {
        [table beginUpdates];
        [table endUpdates];
    } else {
        [UIView performWithoutAnimation:^{
            [table beginUpdates];
            [table endUpdates];
        }];
    }
}

- (void)cellDidLayoutWithContentWidth:(CGFloat)width {
    if (!self.isViewLoaded) return;
    CGFloat tableWidth = self.table.bounds.size.width;
    if (fabs(width - self.measuredWidth) < 0.5 && fabs(tableWidth - self.measuredTableWidth) < 0.5) return;
    self.measuredWidth = width;
    self.measuredTableWidth = tableWidth;
    if (fabs(width - self.heightWidth) < 0.5 || self.heightUpdatePending) return;
    // Heights were computed for a different width than the cells really got.
    // Re-read them once, outside this layout pass. Width never depends on
    // height, so the second pass reports the same width and this stops.
    self.heightUpdatePending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NRMRootListController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.heightUpdatePending = NO;
        [strongSelf updateRowHeightsAnimated:NO];
    });
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self.servingTimer invalidate];
    self.servingTimer = nil;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.observing) {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
            (__bridge CFStringRef)NRMStateDidChangeNotification, NULL);
    }
    [self.servingTimer invalidate];
}

- (void)foreground:(NSNotification *)notification {
    if (self.isViewLoaded && self.view.window) {
        [self reloadModel];
    }
}

- (void)startServingTimer {
    [self.servingTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.servingTimer = [NSTimer scheduledTimerWithTimeInterval:10.0 repeats:YES block:^(NSTimer *timer) {
        [[NRMServing shared] refreshWithCompletion:nil];
    }];
    self.servingTimer.tolerance = 2.0;
    [[NRMServing shared] refreshWithCompletion:nil];
    (void)weakSelf;
}

- (void)servingUpdated:(NSNotification *)notification {
    self.servingSamples = [NRMServing shared].samples;
    [self refreshCells];
}

- (void)stateChangedExternally {
    if (!self.busy && self.isViewLoaded) {
        [self reloadModel];
    }
}

static void NRMStateChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                    const void *object, CFDictionaryRef userInfo) {
    NRMRootListController *controller = (__bridge NRMRootListController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller stateChangedExternally];
    });
}

#pragma mark Model

- (void)reloadModel {
    __weak typeof(self) weakSelf = self;
    [[NRMEngine shared] loadSIMsWithCompletion:^(NSArray<NRMSIM *> *sims, NSString *error) {
        NRMRootListController *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *keep = strongSelf.currentSIM.uuid ?: strongSelf.preferredUUID;
        strongSelf.sims = sims;
        strongSelf.loadError = error;
        strongSelf.loaded = YES;
        NSInteger index = 0;
        for (NSInteger i = 0; i < (NSInteger)sims.count; i++) {
            if (keep ? [sims[i].uuid isEqualToString:keep] : sims[i].isDataSIM) {
                index = i;
            }
        }
        strongSelf.currentIndex = index;
        for (NRMSIM *sim in sims) {
            [strongSelf resetDraftForSIM:sim force:[strongSelf.justApplied containsObject:sim.uuid]];
            if (sim.policy == NRMPolicyStateProbation && !strongSelf.watching[sim.uuid]) {
                [strongSelf startWatchForSIM:sim.uuid];
            }
        }
        [strongSelf.justApplied removeAllObjects];
        [strongSelf.table reloadData];
    }];
}

- (NRMSIM *)currentSIM {
    return self.currentIndex >= 0 && self.currentIndex < (NSInteger)self.sims.count ? self.sims[self.currentIndex] : nil;
}

- (NSSet<NSNumber *> *)storedSelectionForSIM:(NRMSIM *)sim rat:(NRMRAT)rat {
    NSArray *domain = rat == NRMRATNR ? sim.domainNR : sim.domainLTE;
    NSArray *stored = rat == NRMRATNR ? sim.selectedNR : sim.selectedLTE;
    // Nothing stored means "all": the RAT is untouched.
    return [NSSet setWithArray:stored ?: domain];
}

- (void)resetDraftForSIM:(NRMSIM *)sim force:(BOOL)force {
    if (!sim.uuid.length) return;
    if (!force && self.drafts[sim.uuid] && [self draftDiffersForSIM:sim]) {
        return; // keep unapplied edits across refreshes
    }
    self.drafts[sim.uuid] = [@{
        @"nr": [[self storedSelectionForSIM:sim rat:NRMRATNR] mutableCopy],
        @"lte": [[self storedSelectionForSIM:sim rat:NRMRATLTE] mutableCopy]
    } mutableCopy];
}

- (NSMutableSet *)mutableDraftForRAT:(NRMRAT)rat {
    NRMSIM *sim = self.currentSIM;
    if (!sim) return [NSMutableSet set];
    if (!self.drafts[sim.uuid]) [self resetDraftForSIM:sim force:YES];
    return self.drafts[sim.uuid][rat == NRMRATNR ? @"nr" : @"lte"];
}

- (NSSet<NSNumber *> *)draftForRAT:(NRMRAT)rat {
    return [[self mutableDraftForRAT:rat] copy];
}

- (BOOL)draftDiffersForSIM:(NRMSIM *)sim {
    NSDictionary *draft = self.drafts[sim.uuid];
    if (!draft) return NO;
    return ![draft[@"nr"] isEqualToSet:[self storedSelectionForSIM:sim rat:NRMRATNR]] ||
           ![draft[@"lte"] isEqualToSet:[self storedSelectionForSIM:sim rat:NRMRATLTE]];
}

- (BOOL)hasUnappliedChanges {
    NRMSIM *sim = self.currentSIM;
    if (!sim) return NO;
    if ([self draftDiffersForSIM:sim]) return YES;
    // A stored selection that is not in force (rolled back, reverted) can be re-applied.
    BOOL storedSomething = sim.selectedNR != nil || sim.selectedLTE != nil;
    return storedSomething && (sim.policy == NRMPolicyStateDefault || sim.policy == NRMPolicyStateReverted);
}

- (NSDictionary *)servingSampleForUUID:(NSString *)uuid {
    for (NSDictionary *sample in self.servingSamples) {
        if ([sample[@"uuid"] isEqual:uuid]) return sample;
    }
    return nil;
}

#pragma mark Status text

- (NSString *)statusTitleForSIM:(NRMSIM *)sim {
    if (!sim.present) return NRMLocalized(@"SIM not inserted");
    NSNumber *elapsed = self.watching[sim.uuid];
    switch (sim.policy) {
        case NRMPolicyStateProbation:
            if (elapsed) {
                return [NSString stringWithFormat:NRMLocalized(@"Checking service %lds"), (long)elapsed.integerValue];
            }
            return NRMLocalized(@"Checking service");
        case NRMPolicyStateRestricted: return NRMLocalized(@"Restricted");
        case NRMPolicyStateReverted: return NRMLocalized(@"Reset by system");
        case NRMPolicyStateNeedsRecovery: return NRMLocalized(@"Needs restore");
        case NRMPolicyStateDefault:
        default: return NRMLocalized(@"System default");
    }
}

- (UIColor *)statusColorForSIM:(NRMSIM *)sim {
    switch (sim.policy) {
        case NRMPolicyStateProbation: return UIColor.systemYellowColor;
        case NRMPolicyStateRestricted: return UIColor.systemOrangeColor;
        case NRMPolicyStateReverted: return UIColor.systemPurpleColor;
        case NRMPolicyStateNeedsRecovery: return UIColor.systemRedColor;
        case NRMPolicyStateDefault:
        default: return UIColor.systemGrayColor;
    }
}

- (NSString *)bannerText {
    if (self.transientMessage) return self.transientMessage;
    if (self.loadError && self.sims.count == 0) {
        return [NSString stringWithFormat:@"%@ (%@)", NRMLocalized(@"Could not read SIM information."), self.loadError];
    }
    NRMSIM *sim = self.currentSIM;
    if (!sim) return self.loaded ? NRMLocalized(@"No SIM card found.") : nil;
    if (!sim.present) return NRMLocalized(@"This SIM is not in the phone. Its saved restriction is kept until it is back or restored.");
    if (sim.readError) return NRMLocalized(@"Could not read this SIM's band table.");
    if (sim.policy == NRMPolicyStateNeedsRecovery) return NRMLocalized(@"An earlier change was interrupted. Tap Restore default.");
    if (sim.policy == NRMPolicyStateReverted) return NRMLocalized(@"iOS reset the band table (reboot or carrier update). The daemon re-applies it automatically, or tap Apply.");
    if (sim.policy == NRMPolicyStateProbation) return NRMLocalized(@"Confirming the network still has service. If there is none for 30 seconds the original bands are restored automatically.");
    NSString *kind = sim.lastEvent[@"kind"];
    if ([kind isEqual:@"rollback"]) return NRMLocalized(@"Restored automatically: no service for 30 seconds after applying. Adjust the selection and apply again.");
    if ([kind isEqual:@"recovered"]) return NRMLocalized(@"An interrupted change was undone; the original bands are back.");
    if ([kind isEqual:@"mismatch"]) return NRMLocalized(@"The modem did not accept the selection; the original bands were restored.");
    if (!sim.writable) return NRMLocalized(@"This SIM cannot be changed right now.");
    return nil;
}

- (UIColor *)bannerColor {
    if (self.transientColor) return self.transientColor;
    NRMSIM *sim = self.currentSIM;
    if (sim.policy == NRMPolicyStateProbation) return UIColor.systemYellowColor;
    if (sim.policy == NRMPolicyStateNeedsRecovery || [sim.lastEvent[@"kind"] isEqual:@"rollback"]) return UIColor.systemRedColor;
    if (sim.policy == NRMPolicyStateReverted) return UIColor.systemPurpleColor;
    return UIColor.systemOrangeColor;
}

- (NSString *)bannerSymbol {
    NRMSIM *sim = self.currentSIM;
    if (sim.policy == NRMPolicyStateProbation) return @"antenna.radiowaves.left.and.right";
    if ([sim.lastEvent[@"kind"] isEqual:@"rollback"] || [sim.lastEvent[@"kind"] isEqual:@"recovered"]) {
        return @"arrow.uturn.backward.circle.fill";
    }
    return @"exclamationmark.triangle.fill";
}

#pragma mark Cell refresh and layout

- (void)refreshCells {
    if (!self.isViewLoaded) return;
    for (UITableViewCell *cell in self.table.visibleCells) {
        if ([cell isKindOfClass:NRMCardCell.class]) {
            [(NRMCardCell *)cell reloadFromModel];
        }
    }
}

- (void)relayout {
    [self.table reloadData];
}

- (CGFloat)contentWidthForTable:(UITableView *)tableView {
    CGFloat tableWidth = tableView.bounds.size.width;
    if (self.measuredWidth > 0) {
        // What the cells really got, adjusted if the table has resized since.
        return MAX(self.measuredWidth + (tableWidth - self.measuredTableWidth), 200.0);
    }
    CGFloat width = tableWidth;
    if (tableView.style == UITableViewStyleInsetGrouped) {
        width -= tableView.layoutMargins.left + tableView.layoutMargins.right;
    }
    return MAX(width, 200.0);
}

// Preferences caches each specifier's cell, so a card scrolled back into view
// was shown as it was last drawn (the Apply bar only caught up on the next
// 10 s serving refresh). Bring every card up to date as it appears.
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([PSListController instancesRespondToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)]) {
        [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    }
    if ([cell isKindOfClass:NRMCardCell.class]) [(NRMCardCell *)cell reloadFromModel];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *kind = [self sectionKindAtIndex:indexPath.section];
    Class cellClass = NRMCellClassForKind(kind);
    if (kind && [cellClass respondsToSelector:@selector(heightForKind:width:model:)]) {
        CGFloat width = [self contentWidthForTable:tableView];
        self.heightWidth = width;
        return [cellClass heightForKind:kind width:width model:self];
    }
    return 44.0;
}

- (BOOL)sectionIsEmpty:(NSInteger)section {
    NSString *kind = [self sectionKindAtIndex:section];
    if ([kind isEqual:NRMSectionSIM]) return self.sims.count < 2;
    if ([kind isEqual:NRMSectionBanner]) return self.bannerText.length == 0;
    return NO;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if ([self sectionIsEmpty:section]) return CGFLOAT_MIN;
    return section == 0 ? 4.0 : 1.0; // cards carry their own 5 pt margin: 12 pt between cards
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    if ([self sectionIsEmpty:section]) return CGFLOAT_MIN;
    return 1.0;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    UIView *view = [UIView new];
    view.backgroundColor = UIColor.clearColor;
    return view;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    UIView *view = [UIView new];
    view.backgroundColor = UIColor.clearColor;
    return view;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return nil;
}

#pragma mark Actions from cells

- (void)selectSIMAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.sims.count || index == self.currentIndex) return;
    self.currentIndex = index;
    self.preferredUUID = self.sims[index].uuid;
    self.transientMessage = nil;
    self.transientColor = nil;
    // Animate in place (the selector's thumb slides); heights follow the new SIM's bands.
    [self refreshCells];
    [self updateRowHeightsAnimated:YES];
}

- (void)toggleBand:(NSInteger)band rat:(NRMRAT)rat {
    if (self.busy) return;
    NSMutableSet *draft = [self mutableDraftForRAT:rat];
    NSNumber *value = @(band);
    if ([draft containsObject:value]) {
        [draft removeObject:value];
    } else {
        [draft addObject:value];
    }
    self.transientMessage = nil;
    [self refreshCells];
}

- (void)selectAll:(BOOL)all rat:(NRMRAT)rat {
    if (self.busy) return;
    NRMSIM *sim = self.currentSIM;
    NSMutableSet *draft = [self mutableDraftForRAT:rat];
    [draft removeAllObjects];
    if (all) [draft addObjectsFromArray:rat == NRMRATNR ? sim.domainNR : sim.domainLTE];
    [self refreshCells];
}

- (void)refreshTapped {
    [[NRMServing shared] refreshWithCompletion:nil];
    [self reloadModel];
}

- (void)openURLString:(NSString *)string {
    NSURL *url = string.length ? [NSURL URLWithString:string] : nil;
    if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)openRepository {
    NSURL *url = [NSURL URLWithString:@"https://github.com/doimty/NRManager"];
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)presentAlertTitle:(NSString *)title message:(NSString *)message
                  confirm:(NSString *)confirm destructive:(BOOL)destructive action:(void (^)(void))action {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
        preferredStyle:UIAlertControllerStyleAlert];
    if (action) {
        [alert addAction:[UIAlertAction actionWithTitle:NRMLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:confirm
            style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
            handler:^(UIAlertAction *a) { action(); }]];
    } else {
        [alert addAction:[UIAlertAction actionWithTitle:NRMLocalized(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    }
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSString *)messageForResult:(NSDictionary *)result {
    NSString *code = result[NRMResultErrorKey] ?: NRMErrorInternal;
    NSString *key = [@"error." stringByAppendingString:code];
    NSString *text = NRMLocalized(key);
    if ([text isEqualToString:key]) text = NRMLocalized(@"error.internal");
    NSString *detail = result[NRMResultMessageKey];
    return detail.length ? [NSString stringWithFormat:@"%@\n\n%@", text, detail] : text;
}

- (void)applyTapped {
    NRMSIM *sim = self.currentSIM;
    if (!sim || self.busy) return;
    NSSet *nr = [self draftForRAT:NRMRATNR];
    NSSet *lte = [self draftForRAT:NRMRATLTE];
    if (sim.domainLTE.count > 0 && lte.count == 0) {
        [self presentAlertTitle:NRMLocalized(@"Keep at least one LTE band") message:NRMLocalized(@"Without any LTE band the phone has no service.")
            confirm:nil destructive:NO action:nil];
        return;
    }
    BOOL nrAll = [nr isEqualToSet:[NSSet setWithArray:sim.domainNR]];
    BOOL lteAll = [lte isEqualToSet:[NSSet setWithArray:sim.domainLTE]];
    NSArray *sortedNR = nrAll ? nil : [nr.allObjects sortedArrayUsingSelector:@selector(compare:)];
    NSArray *sortedLTE = lteAll ? nil : [lte.allObjects sortedArrayUsingSelector:@selector(compare:)];
    void (^go)(void) = ^{
        [self performApplyNR:sortedNR lte:sortedLTE sim:sim];
    };
    if (!lteAll || (sim.domainNR.count > 0 && nr.count == 0)) {
        NSString *message = nr.count == 0 && sim.domainNR.count > 0
            ? NRMLocalized(@"5G will be turned off for this SIM.")
            : NRMLocalized(@"Limiting LTE can leave you without service where those bands are not deployed.");
        message = [message stringByAppendingFormat:@"\n\n%@", NRMLocalized(@"If the phone has no service for 30 seconds, the original bands are restored automatically.")];
        [self presentAlertTitle:NRMLocalized(@"Apply this selection?") message:message
            confirm:NRMLocalized(@"Apply") destructive:NO action:go];
        return;
    }
    go();
}

- (void)performApplyNR:(NSArray *)nr lte:(NSArray *)lte sim:(NRMSIM *)sim {
    self.busy = YES;
    self.transientMessage = nil;
    self.transientColor = nil;
    [self refreshCells];
    __weak typeof(self) weakSelf = self;
    [[NRMEngine shared] applyToSIM:sim.uuid nr:nr lte:lte completion:^(NSDictionary *result) {
        NRMRootListController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = NO;
        if ([result[NRMResultSuccessKey] boolValue]) {
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
            // Keep the applied selection as the draft. Clearing it let a refresh
            // that ran before reloadModel finished rebuild the draft from the
            // pre-apply table, which then read as "Unapplied changes".
            if (!strongSelf.justApplied) strongSelf.justApplied = [NSMutableSet set];
            [strongSelf.justApplied addObject:sim.uuid];
            strongSelf.drafts[sim.uuid] = [@{
                @"nr": [NSMutableSet setWithArray:nr ?: (sim.domainNR ?: @[])],
                @"lte": [NSMutableSet setWithArray:lte ?: (sim.domainLTE ?: @[])]
            } mutableCopy];
            if ([result[NRMResultProbationKey] boolValue]) {
                [strongSelf startWatchForSIM:sim.uuid];
            } else {
                strongSelf.transientMessage = NRMLocalized(@"Applied and verified.");
                strongSelf.transientColor = UIColor.systemGreenColor;
            }
        } else {
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
            [strongSelf presentAlertTitle:NRMLocalized(@"Could not apply") message:[strongSelf messageForResult:result]
                confirm:nil destructive:NO action:nil];
        }
        [strongSelf reloadModel];
    }];
}

- (void)startWatchForSIM:(NSString *)uuid {
    if (self.watching[uuid]) return;
    self.watching[uuid] = @0;
    __weak typeof(self) weakSelf = self;
    [[NRMEngine shared] watchProbationForSIM:uuid progress:^(NSTimeInterval elapsed, NSNumber *registered) {
        NRMRootListController *strongSelf = weakSelf;
        if (!strongSelf.watching[uuid]) return;
        strongSelf.watching[uuid] = @((NSInteger)elapsed);
        [strongSelf refreshCells];
    } completion:^(NSDictionary *result) {
        NRMRootListController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.watching removeObjectForKey:uuid];
        if ([result[NRMResultErrorKey] isEqual:NRMErrorNoService]) {
            [strongSelf presentAlertTitle:NRMLocalized(@"Original bands restored")
                message:NRMLocalized(@"The phone had no service for 30 seconds after the change, so NR Manager put the original bands back. Your selection is kept so you can adjust it.")
                confirm:nil destructive:NO action:nil];
        } else if ([result[NRMResultSuccessKey] boolValue] && ![result[NRMResultNoWriteKey] boolValue]) {
            strongSelf.transientMessage = NRMLocalized(@"Applied and verified. Service confirmed.");
            strongSelf.transientColor = UIColor.systemGreenColor;
        }
        [strongSelf reloadModel];
    }];
}

- (void)restoreTapped {
    NRMSIM *sim = self.currentSIM;
    if (!sim || self.busy) return;
    __weak typeof(self) weakSelf = self;
    [self presentAlertTitle:NRMLocalized(@"Restore default bands?")
        message:NRMLocalized(@"The original NR and LTE band table of this SIM is written back and verified.")
        confirm:NRMLocalized(@"Restore") destructive:YES action:^{
            NRMRootListController *strongSelf = weakSelf;
            strongSelf.busy = YES;
            [strongSelf refreshCells];
            [[NRMEngine shared] restoreSIM:sim.uuid completion:^(NSDictionary *result) {
                NRMRootListController *inner = weakSelf;
                inner.busy = NO;
                inner.drafts[sim.uuid] = nil;
                if ([result[NRMResultSuccessKey] boolValue]) {
                    inner.transientMessage = NRMLocalized(@"Original bands restored.");
                    inner.transientColor = UIColor.systemGreenColor;
                } else {
                    [inner presentAlertTitle:NRMLocalized(@"Could not restore") message:[inner messageForResult:result]
                        confirm:nil destructive:NO action:nil];
                }
                [inner reloadModel];
            }];
        }];
}

@end
