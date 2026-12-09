#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#import "../noteful-presenter/vector/NFVectorCameraView.h"
#import "../noteful-presenter/vector/NFInkOutline.h"
#import <math.h>

typedef NS_ENUM(NSInteger, VNTool) { VNPen, VNHighlighter, VNEraser };

static NSArray<UIColor *> *VNColors(void) {
    return @[[UIColor colorWithRed:.10 green:.11 blue:.14 alpha:1],
        [UIColor colorWithRed:.10 green:.32 blue:.82 alpha:1],
        [UIColor colorWithRed:.80 green:.15 blue:.20 alpha:1],
        [UIColor colorWithRed:.52 green:.22 blue:.81 alpha:1],
        [UIColor colorWithRed:.96 green:.79 blue:.12 alpha:1],
        [UIColor colorWithRed:.12 green:.65 blue:.34 alpha:1]];
}
static UIColor *VNStrokeColor(NSDictionary *stroke) {
    NSArray *colors=VNColors();
    NSUInteger index=[stroke[@"color"] unsignedIntegerValue];
    UIColor *c=colors[MIN(index,colors.count-1)];
    return [c colorWithAlphaComponent:[stroke[@"marker"] boolValue] ? .30 : 1.0];
}
static CGPathRef VNOutline(NSArray *samples) CF_RETURNS_RETAINED {
    NSUInteger count=samples.count;
    if (!count) return NULL;
    // Keep the full stored stroke. For long gestures, sample evenly within
    // the existing engine's input limit, including the last point.
    NSUInteger n=MIN(count,2048);
    NSMutableData *data=[NSMutableData dataWithLength:n*sizeof(NFInkSample)];
    NFInkSample *buffer=data.mutableBytes;
    for (NSUInteger i=0;i<n;i++) {
        NSArray *p=samples[n==1?0:i*(count-1)/(n-1)];
        buffer[i]=(NFInkSample){CGPointMake([p[0] doubleValue],[p[1] doubleValue]),[p[2] doubleValue]};
    }
    return NFCreateInkOutline(buffer,n,NULL);
}
@interface VNCanvas : NFVectorCameraView
@property(nonatomic,copy) void (^pencilInput)(UITouch *, UIEvent *, NSInteger);
@end
@implementation VNCanvas
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,0);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,1);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,2);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,3);
}
@end

// A reusable, scrollable library/page list rather than an unbounded action sheet.
@interface VNList : UITableViewController
@property(nonatomic,copy) NSArray<NSString *> *names;
@property(nonatomic,copy) void (^selected)(NSUInteger);
@property(nonatomic,copy) void (^manage)(NSUInteger);
@end
@implementation VNList
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { (void)table;(void)section;return self.names.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"row"];
    if (!cell) cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
    cell.textLabel.text=self.names[index.row];cell.accessoryType=self.manage?UITableViewCellAccessoryDetailButton:UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    void (^block)(NSUInteger)=self.selected;
    [self dismissViewControllerAnimated:YES completion:^{if(block)block(index.row);}];
}
- (void)tableView:(UITableView *)table accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)index {
    (void)table;void (^block)(NSUInteger)=self.manage;
    [self dismissViewControllerAnimated:YES completion:^{if(block)block(index.row);}];
}
@end

@interface VNEditor : UIViewController <UIDocumentPickerDelegate,UIGestureRecognizerDelegate>
@end
@implementation VNEditor {
    VNCanvas *_canvas;
    UIStackView *_toolbar;
    UISegmentedControl *_tools, *_widths, *_palette;
    UILabel *_pageLabel;
    CAShapeLayer *_liveInk;
    NSMutableArray<NSArray *> *_samples;
    NSMutableArray<NSDictionary *> *_strokes;
    NSMutableArray<NSArray *> *_undo, *_redo;
    NSMutableDictionary<NSString *,NSArray *> *_pages;
    NSMutableArray<NSString *> *_pageOrder;
    NSMutableDictionary<NSString *,NSNumber *> *_pdfPages;
    BOOL _legacyPages;
    dispatch_queue_t _inkWriteQueue;
    NSUInteger _saveGeneration;
    UIWindow *_outputWindow;
    NFVectorCameraView *_outputCanvas;
    NFIndependentPage *_outputBase;
    CAShapeLayer *_outputInk;
    UIButton *_presentButton;
    NSUInteger _outputPreviewRevision;
    NSMutableDictionary<NSString *,NFVectorPaint *> *_paintCache;
    NSURL *_root, *_folder;
    NSString *_title;
    CGPDFDocumentRef _pdf;
    NFIndependentPage *_base;
    CGRect _model, _pinchStart, _panStart;
    CGPoint _anchor;
    CGSize _oldSize;
    NSUInteger _pageNumber, _pageCount, _revision, _previewRevision;
    NSUInteger _colorIndex;
    BOOL _presenting, _drawing, _previewPending;
    VNTool _tool;
    CADisplayLink *_inkTick;
    CFTimeInterval _lastPresent;
    NSMutableArray<NSNumber *> *_frameIntervals;
}
- (BOOL)prefersStatusBarHidden { return NO; }
- (BOOL)prefersHomeIndicatorAutoHidden { return NO; }
- (void)dealloc { if (_pdf) CGPDFDocumentRelease(_pdf); }
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)alert:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"VectorNotes" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.whiteColor;
    _canvas=[[VNCanvas alloc] initWithFrame:self.view.bounds device:MTLCreateSystemDefaultDevice()];
    if (!_canvas) { [self alert:@"Metal is unavailable on this device."]; return; }
    _canvas.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    _canvas.multipleTouchEnabled=YES;
    _canvas.preferredFramesPerSecond=MIN(120,UIScreen.mainScreen.maximumFramesPerSecond);
    [self.view addSubview:_canvas];
    // The same MTKView, two-in-flight driver and camera mailbox as the fixture.
    for (UIGestureRecognizer *g in [_canvas.gestureRecognizers copy]) [_canvas removeGestureRecognizer:g];
    UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinch:)];
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    pan.maximumNumberOfTouches=1;pan.minimumNumberOfTouches=1;
    for (UIGestureRecognizer *g in @[pinch,pan]) {
        g.allowedTouchTypes=@[@(UITouchTypeDirect)];g.delegate=self;[_canvas addGestureRecognizer:g];
    }
    _liveInk=[CAShapeLayer layer]; _liveInk.fillColor=UIColor.blackColor.CGColor;
    _liveInk.fillRule=kCAFillRuleNonZero; [_canvas.layer addSublayer:_liveInk];
    __weak VNEditor *weakSelf=self;
    _canvas.pencilInput=^(UITouch *t,UIEvent *e,NSInteger phase){[weakSelf input:t event:e phase:phase];};
    _canvas.didPresentFrame=^(uint64_t revision,CFTimeInterval cameraTime,CFTimeInterval presented) {
        (void)cameraTime;
        VNEditor *s=weakSelf;if (!s||presented<=0) return;
        if (s->_previewRevision && revision>=s->_previewRevision && !s->_drawing) {
            s->_liveInk.path=NULL;s->_previewRevision=0;
        }
        if (s->_lastPresent && presented-s->_lastPresent<.25) {
            [s->_frameIntervals addObject:@((presented-s->_lastPresent)*1000)];
            if (s->_frameIntervals.count>10000) [s->_frameIntervals removeObjectsInRange:NSMakeRange(0,1000)];
        }
        s->_lastPresent=presented;
    };
    _frameIntervals=[NSMutableArray array];
    _inkTick=[CADisplayLink displayLinkWithTarget:self selector:@selector(updatePreview)];
    _inkTick.preferredFramesPerSecond=MIN(120,UIScreen.mainScreen.maximumFramesPerSecond);[_inkTick addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _inkTick.paused=YES;
    _root=[[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Notebooks" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:_root withIntermediateDirectories:YES attributes:nil error:nil];
    _paintCache=[NSMutableDictionary dictionary];
    _inkWriteQueue=dispatch_queue_create("com.scinsta.vectornotes.ink-writes",DISPATCH_QUEUE_SERIAL);
    _tools=[[UISegmentedControl alloc] initWithItems:@[@"Pen",@"Marker",@"Erase"]];_tools.selectedSegmentIndex=0;
    [_tools addTarget:self action:@selector(toolChanged) forControlEvents:UIControlEventValueChanged];
    _widths=[[UISegmentedControl alloc] initWithItems:@[@"S",@"M",@"L"]];_widths.selectedSegmentIndex=1;
    _palette=[[UISegmentedControl alloc] initWithItems:@[@"●",@"●",@"●",@"●",@"●",@"●"]];
    for(NSUInteger i=0;i<VNColors().count;i++) {
        UIImage *swatch=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(18,18)] imageWithActions:^(UIGraphicsImageRendererContext *c){
            [VNColors()[i] setFill];[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1,1,16,16)] fill];(void)c;
        }];
        [_palette setImage:[swatch imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forSegmentAtIndex:i];
    }
    _palette.selectedSegmentIndex=0;
    [_palette addTarget:self action:@selector(colorChanged) forControlEvents:UIControlEventValueChanged];
    _pageLabel=[UILabel new];_pageLabel.font=[UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    UIStackView *top=[[UIStackView alloc] initWithArrangedSubviews:@[[self button:@"Library" action:@selector(library)],_tools,_palette,_widths,[self button:@"Undo" action:@selector(undo)],[self button:@"Redo" action:@selector(redo)]]];
    _presentButton=[self button:@"Present" action:@selector(togglePresenter)];
    UIStackView *bottom=[[UIStackView alloc] initWithArrangedSubviews:@[[self button:@"Import PDF" action:@selector(importPDF)],[self button:@"◀" action:@selector(previous)],_pageLabel,[self button:@"▶" action:@selector(next)],[self button:@"Pages" action:@selector(pageList)],[self button:@"Fit" action:@selector(fit)],_presentButton]];
    for(UIStackView *row in @[top,bottom]) {row.spacing=8;row.alignment=UIStackViewAlignmentCenter;row.distribution=UIStackViewDistributionEqualSpacing;}
    _toolbar=[[UIStackView alloc] initWithArrangedSubviews:@[top,bottom]];
    _toolbar.axis=UILayoutConstraintAxisVertical;_toolbar.spacing=8;_toolbar.layoutMargins=UIEdgeInsetsMake(8,12,8,12);_toolbar.layoutMarginsRelativeArrangement=YES;
    _toolbar.backgroundColor=[UIColor colorWithWhite:1 alpha:.98];_toolbar.layer.cornerRadius=12;
    _toolbar.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:_toolbar];
    [NSLayoutConstraint activateConstraints:@[[_toolbar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:4],[_toolbar.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:8],[_toolbar.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-8]]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:) name:UIScreenDidConnectNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:) name:UIScreenDidDisconnectNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:) name:UIScreenModeDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    NSString *last=[NSUserDefaults.standardUserDefaults stringForKey:@"lastNotebook"];
    if (last.length && [NSFileManager.defaultManager fileExistsAtPath:[[_root URLByAppendingPathComponent:last] URLByAppendingPathComponent:@"notes.json"].path]) [self openFolder:[_root URLByAppendingPathComponent:last]];
    else [self newNotebook:nil];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_canvas) return;
    CGSize size=_canvas.bounds.size;
    if (!CGSizeEqualToSize(size,_oldSize)&&size.width>0&&size.height>0) { _oldSize=size;[self fit]; }
}
- (NSString *)pageKey { return (_pageNumber>0&&_pageNumber<=_pageOrder.count)?_pageOrder[_pageNumber-1]:nil; }
- (NSURL *)inkURL:(NSString *)key folder:(NSURL *)folder {
    return [[folder URLByAppendingPathComponent:@"Ink" isDirectory:YES] URLByAppendingPathComponent:[key stringByAppendingString:@".json"]];
}
- (BOOL)writeJSON:(id)object to:(NSURL *)url error:(NSError **)error {
    NSData *data=[NSJSONSerialization dataWithJSONObject:object options:0 error:error];
    return data&&[data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (BOOL)save {
    ++_saveGeneration;
    if(_inkWriteQueue)dispatch_sync(_inkWriteQueue, ^{});
    if (!_folder||!_pages||!_strokes||!self.pageKey) return YES;
    _pages[self.pageKey]=[_strokes copy];
    NSError *error=nil;
    NSURL *ink=[_folder URLByAppendingPathComponent:@"Ink" isDirectory:YES];
    BOOL ok=[NSFileManager.defaultManager createDirectoryAtURL:ink withIntermediateDirectories:YES attributes:nil error:&error];
    // Migration writes every legacy page before replacing its original manifest.
    if(ok && _legacyPages) {
        for(NSString *key in _pages) if(![self writeJSON:_pages[key] to:[self inkURL:key folder:_folder] error:&error]) {ok=NO;break;}
    } else if(ok) ok=[self writeJSON:_pages[self.pageKey] to:[self inkURL:self.pageKey folder:_folder] error:&error];
    NSDictionary *data=@{@"version":@2,@"title":_title?:@"Notebook",@"count":@(_pageCount),@"current":@(_pageNumber),@"order":_pageOrder,@"pdfPages":_pdfPages};
    if(ok) ok=[self writeJSON:data to:[_folder URLByAppendingPathComponent:@"notes.json"] error:&error];
    if(!ok) {[self alert:error.localizedDescription?:@"Could not save notebook."];return NO;}
    _legacyPages=NO;return YES;
}
- (void)scheduleInkSave {
    if(!_folder||!_strokes||!self.pageKey)return;
    if(_legacyPages){[self save];return;}
    NSUInteger generation=++_saveGeneration;
    NSArray *snapshot=[_strokes copy];NSString *key=self.pageKey;
    NSURL *url=[self inkURL:key folder:_folder];_pages[key]=snapshot;
    __weak VNEditor *weak=self;
    // Persist the latest completed gesture off the drawing/render thread.
    dispatch_async(_inkWriteQueue,^{
        VNEditor *e=weak;if(!e)return;
        NSError *error=nil;BOOL ok=[e writeJSON:snapshot to:url error:&error];
        if(!ok)dispatch_async(dispatch_get_main_queue(),^{if(generation==e->_saveGeneration)[e alert:error.localizedDescription?:@"Could not save ink."];});
    });
}
- (void)backgrounded:(NSNotification *)note { (void)note;if(!_drawing)[self save]; }
- (void)newNotebook:(NSURL *)pdfURL {
    if(_drawing||![self save])return;
    NSURL *folder=[_root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error=nil;NSFileManager *fm=NSFileManager.defaultManager;
    if (![fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) { [self alert:error.localizedDescription];return; }
    CGPDFDocumentRef pdf=NULL;
    if(pdfURL) {
        NSURL *dest=[folder URLByAppendingPathComponent:@"source.pdf"];
        if([fm copyItemAtURL:pdfURL toURL:dest error:&error]) pdf=CGPDFDocumentCreateWithURL((__bridge CFURLRef)dest);
        if(!pdf||!CGPDFDocumentGetNumberOfPages(pdf)||CGPDFDocumentIsEncrypted(pdf)&&!CGPDFDocumentIsUnlocked(pdf)) {
            if(pdf)CGPDFDocumentRelease(pdf);[fm removeItemAtURL:folder error:nil];
            [self alert:error.localizedDescription?:@"The PDF is empty, locked or invalid."];return;
        }
    }
    if(_pdf)CGPDFDocumentRelease(_pdf);_pdf=pdf;
    _folder=folder;_title=pdfURL?pdfURL.lastPathComponent.stringByDeletingPathExtension:@"Untitled notebook";
    _pages=[NSMutableDictionary dictionary];_pageOrder=[NSMutableArray array];_pdfPages=[NSMutableDictionary dictionary];_legacyPages=NO;
    _pageCount=pdf?CGPDFDocumentGetNumberOfPages(pdf):1;_pageNumber=1;
    for(NSUInteger i=1;i<=_pageCount;i++){NSString *key=NSUUID.UUID.UUIDString;[_pageOrder addObject:key];if(pdf)_pdfPages[key]=@(i);}
    [self loadPage];if([self save])[NSUserDefaults.standardUserDefaults setObject:folder.lastPathComponent forKey:@"lastNotebook"];
}
- (void)openFolder:(NSURL *)folder {
    if(_drawing||![self save])return;
    NSData *raw=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"notes.json"]];
    NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if (![d isKindOfClass:NSDictionary.class]) {[self alert:@"Could not read notebook."];return;}
    CGPDFDocumentRef pdf=NULL;
    NSURL *source=[folder URLByAppendingPathComponent:@"source.pdf"];
    if([NSFileManager.defaultManager fileExistsAtPath:source.path]) {
        pdf=CGPDFDocumentCreateWithURL((__bridge CFURLRef)source);
        if(!pdf||!CGPDFDocumentGetNumberOfPages(pdf)||CGPDFDocumentIsEncrypted(pdf)&&!CGPDFDocumentIsUnlocked(pdf)){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Could not read the notebook PDF."];return;}
    }
    NSMutableArray *order=[NSMutableArray array];NSMutableDictionary *mapping=[NSMutableDictionary dictionary];
    BOOL legacy=[d[@"version"] integerValue]<2;
    if(legacy){
        NSUInteger count=MAX(1,[d[@"count"] unsignedIntegerValue]);
        for(NSUInteger i=1;i<=count;i++){NSString *key=[NSString stringWithFormat:@"%lu",(unsigned long)i];[order addObject:key];if(pdf&&i<=CGPDFDocumentGetNumberOfPages(pdf))mapping[key]=@(i);}
    }else{
        if(![d[@"order"] isKindOfClass:NSArray.class]||![d[@"pdfPages"] isKindOfClass:NSDictionary.class]){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Invalid notebook manifest."];return;}
        for(id key in d[@"order"]) {
            if(![key isKindOfClass:NSString.class]||![key length]||[key containsString:@"/"]||[key isEqual:@"."]||[key isEqual:@".."]||[order containsObject:key]){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Invalid page identity."];return;}
            [order addObject:key];id index=d[@"pdfPages"][key];if([index isKindOfClass:NSNumber.class])mapping[key]=index;
        }
        if(!order.count){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Notebook has no pages."];return;}
    }
    if(_pdf)CGPDFDocumentRelease(_pdf);_pdf=pdf;_folder=folder;_title=[d[@"title"] isKindOfClass:NSString.class]?d[@"title"]:@"Notebook";
    _legacyPages=legacy;_pages=legacy&&[d[@"pages"] isKindOfClass:NSDictionary.class]?[d[@"pages"] mutableCopy]:[NSMutableDictionary dictionary];
    _pageOrder=order;_pdfPages=mapping;_pageCount=order.count;_pageNumber=MAX(1,MIN(_pageCount,[d[@"current"] unsignedIntegerValue]));
    [NSUserDefaults.standardUserDefaults setObject:folder.lastPathComponent forKey:@"lastNotebook"];
    [self loadPage];
}
- (NSArray *)inkForKey:(NSString *)key {
    NSArray *cached=_pages[key];if(cached)return cached;
    NSURL *url=[self inkURL:key folder:_folder];
    if(![NSFileManager.defaultManager fileExistsAtPath:url.path])return @[];
    NSData *raw=[NSData dataWithContentsOfURL:url];id data=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if(![data isKindOfClass:NSArray.class])return nil;
    return data;
}
- (CGPDFPageRef)currentPDFPage {
    NSUInteger index=[_pdfPages[self.pageKey] unsignedIntegerValue];
    return _pdf&&index&&index<=CGPDFDocumentGetNumberOfPages(_pdf)?CGPDFDocumentGetPage(_pdf,index):NULL;
}
- (void)loadPage {
    _drawing=NO;_liveInk.path=NULL;_outputInk.path=NULL;_previewRevision=0;_previewPending=NO;_inkTick.paused=YES;_base=nil;
    NSArray *ink=[self inkForKey:self.pageKey];
    _strokes=[ink mutableCopy];
    if(!ink){[_canvas installPage:nil revision:++_revision];if(_outputCanvas)[_outputCanvas installPage:nil revision:_revision];[self alert:@"Page ink could not be read. It has not been overwritten."];return;}
    _undo=[NSMutableArray array];_redo=[NSMutableArray array];[_paintCache removeAllObjects];
    CGPDFPageRef pdf=[self currentPDFPage];
    _model=CGRectMake(0,0,840,1080);
    if (pdf) {
        CGRect box=CGPDFPageGetBoxRect(pdf,kCGPDFCropBox);
        int rotation=CGPDFPageGetRotationAngle(pdf);
        if (abs(rotation)%180==90) box.size=CGSizeMake(box.size.height,box.size.width);
        if (box.size.width>0&&box.size.height>0) _model=CGRectMake(0,0,840,840*box.size.height/box.size.width);
    }
    NSError *error=nil;
    _base=[[NFIndependentPage alloc] initWithDevice:_canvas.device bounds:_model paper:UIColor.whiteColor.CGColor PDFPage:pdf ink:@[] error:&error];
    if (!_base) { [self alert:error.localizedDescription?:@"The page renderer could not be prepared."];return; }
    [self prepareOutputPage];[self rebuild];[self fit];_pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)_pageNumber,(unsigned long)_pageCount];
}
- (NFVectorPaint *)paint:(NSDictionary *)stroke {
    NSString *key=stroke[@"id"];NFVectorPaint *paint=_paintCache[key];if (paint) return paint;
    CGPathRef outline=VNOutline(stroke[@"points"]);if (!outline) return nil;
    paint=[[NFVectorPaint alloc] initWithOutline:outline color:VNStrokeColor(stroke).CGColor clip:_model evenOdd:NO blend:NFVectorBlendNormal];
    CGPathRelease(outline);if (paint && key) _paintCache[key]=paint;return paint;
}
- (BOOL)rebuild {
    if (!_base||!_strokes) return NO;
    NSMutableArray *paints=[NSMutableArray arrayWithCapacity:_strokes.count];
    for (NSDictionary *s in _strokes) {NFVectorPaint *p=[self paint:s];if (!p) {[self alert:@"A stroke could not be rendered."];return NO;}[paints addObject:p];}
    NSError *error=nil;
    NFIndependentPage *scene=[_base pageByReplacingInk:paints error:&error];
    if (!scene||![_canvas installPage:scene revision:++_revision]) { [self alert:error.localizedDescription?:@"Could not render the edit."];return NO; }
    if(_outputCanvas&&_outputBase){
        NFIndependentPage *out=[_outputBase pageByReplacingInk:paints error:&error];
        if(out)[_outputCanvas installPage:out revision:_revision];
        else {[self stopOutput];[self alert:error.localizedDescription?:@"External page could not be rendered."];}
    }
    return YES;
}
- (void)fit {
    if (CGRectIsEmpty(_model)||!_canvas.bounds.size.width||!_canvas.bounds.size.height) return;
    CGSize s=_canvas.bounds.size;
    CGFloat top=MAX(100,CGRectGetMaxY(_toolbar.frame)+8);
    CGFloat scale=MAX(.001,MIN(s.width/_model.size.width,MAX(1,s.height-top)/_model.size.height))*.98;
    CGFloat w=s.width/scale,h=s.height/scale;
    _canvas.viewport=CGRectMake((_model.size.width-w)/2,(_model.size.height-h)/2-top/(2*scale),w,h);[self syncOutputCamera];
}
- (CGPoint)modelPoint:(CGPoint)p {
    CGRect v=_canvas.viewport;CGSize s=_canvas.bounds.size;
    return CGPointMake(v.origin.x+p.x*v.size.width/s.width,v.origin.y+p.y*v.size.height/s.height);
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { (void)g;return !_drawing; }
- (void)pinch:(UIPinchGestureRecognizer *)g {
    if (_drawing) return;CGPoint p=[g locationInView:_canvas];CGSize s=_canvas.bounds.size;
    CGPoint u=CGPointMake(p.x/s.width,p.y/s.height);
    if (g.state==UIGestureRecognizerStateBegan) {_pinchStart=_canvas.viewport;_anchor=[self modelPoint:p];}
    if (g.state!=UIGestureRecognizerStateBegan&&g.state!=UIGestureRecognizerStateChanged) return;
    CGFloat minW=_model.size.width/32,maxW=_model.size.width*3;
    CGFloat w=fmax(minW,fmin(maxW,_pinchStart.size.width/MAX(.01,g.scale)));
    CGFloat h=w*s.height/s.width;
    _canvas.viewport=CGRectMake(_anchor.x-u.x*w,_anchor.y-u.y*h,w,h);[self syncOutputCamera];
}
- (void)pan:(UIPanGestureRecognizer *)g {
    if (_drawing) return;
    if (g.state==UIGestureRecognizerStateBegan) _panStart=_canvas.viewport;
    if (g.state!=UIGestureRecognizerStateBegan&&g.state!=UIGestureRecognizerStateChanged) return;
    CGPoint d=[g translationInView:_canvas];CGSize s=_canvas.bounds.size;
    _canvas.viewport=CGRectOffset(_panStart,-d.x*_panStart.size.width/s.width,-d.y*_panStart.size.height/s.height);[self syncOutputCamera];
}
- (void)toolChanged { _tool=(VNTool)_tools.selectedSegmentIndex; }
- (void)colorChanged { _colorIndex=(NSUInteger)_palette.selectedSegmentIndex; }
- (CGFloat)diameter:(UITouch *)t {
    NSUInteger width=(NSUInteger)_widths.selectedSegmentIndex;
    CGFloat base=_tool==VNHighlighter?(CGFloat[]){9,16,26}[width]:(CGFloat[]){1.5,3,6}[width];
    if (_tool==VNPen && t.maximumPossibleForce>0) base*=.55+.9*MIN(1,t.force/t.maximumPossibleForce);
    return base;
}
- (void)rememberUndo {[_undo addObject:[_strokes copy]];if(_undo.count>100)[_undo removeObjectAtIndex:0];[_redo removeAllObjects];}
- (void)input:(UITouch *)touch event:(UIEvent *)event phase:(NSInteger)phase {
    if(!_strokes||!_base)return;
    if (phase==0) {
        CGPoint p=[self modelPoint:[touch locationInView:_canvas]];
        if (!CGRectContainsPoint(_model,p)) return;
        // Do not reject the next stroke merely because the preceding GPU frame is pending.
        _previewRevision=0;_outputPreviewRevision=0;
        _drawing=YES;_samples=[NSMutableArray array];_liveInk.path=NULL;_inkTick.paused=NO;
        if (_tool==VNEraser) [self rememberUndo];
    }
    if (!_drawing) return;
    if (phase==3) {
        if (_tool==VNEraser&&_undo.count) {_strokes=[_undo.lastObject mutableCopy];[_undo removeLastObject];[self rebuild];}
        _drawing=NO;_liveInk.path=NULL;_outputInk.path=NULL;_inkTick.paused=YES;return;
    }
    NSArray *points=[event coalescedTouchesForTouch:touch]?:@[touch];
    for (UITouch *t in points) {
        CGPoint p=[self modelPoint:[t locationInView:_canvas]];
        if (_tool==VNEraser) {
            CGFloat radius=15*_canvas.viewport.size.width/_canvas.bounds.size.width;
            CGRect probe=CGRectInset(CGRectMake(p.x,p.y,0,0),-radius,-radius);
            NSIndexSet *hit=[_strokes indexesOfObjectsPassingTest:^BOOL(NSDictionary *s,NSUInteger idx,BOOL *stop){
                (void)idx;(void)stop;
                NFVectorPaint *paint=[self paint:s];if(!paint||!CGRectIntersectsRect(CGPathGetPathBoundingBox(paint.outline),probe))return NO;
                if(CGPathContainsPoint(paint.outline,NULL,p,false))return YES;
                for(NSArray *sample in s[@"points"]) if(hypot([sample[0] doubleValue]-p.x,[sample[1] doubleValue]-p.y)<=radius+[sample[2] doubleValue]*.5)return YES;
                return NO;
            }];
            if(hit.count){[_strokes removeObjectsAtIndexes:hit];[self rebuild];}
        } else {
            NSArray *last=_samples.lastObject;
            if (last && hypot([last[0] doubleValue]-p.x,[last[1] doubleValue]-p.y)<.04) continue;
            [_samples addObject:@[@(p.x),@(p.y),@([self diameter:t])]];_previewPending=YES;
        }
    }
    if(phase==2){
        _drawing=NO;_inkTick.paused=YES;
        if(_tool!=VNEraser&&_samples.count){
            [self updatePreview];[self rememberUndo];
            NSDictionary *stroke=@{@"id":NSUUID.UUID.UUIDString,@"points":[_samples copy],@"color":@(_colorIndex),@"marker":@(_tool==VNHighlighter)};
            [_strokes addObject:stroke];
            if([self rebuild]) {_previewRevision=_revision;_outputPreviewRevision=_revision;}else {_liveInk.path=NULL;_outputInk.path=NULL;_previewRevision=0;}
        }
        [self scheduleInkSave];
    }
}
- (void)updatePreview {
    if (!_previewPending||!_samples.count||_tool==VNEraser)return;
    _previewPending=NO;CGPathRef outline=VNOutline(_samples);if(!outline)return;
    CGRect v=_canvas.viewport;CGSize s=_canvas.bounds.size;
    CGFloat sx=s.width/v.size.width,sy=s.height/v.size.height;
    CGAffineTransform t=CGAffineTransformMake(sx,0,0,sy,-v.origin.x*sx,-v.origin.y*sy);
    CGPathRef screen=CGPathCreateCopyByTransformingPath(outline,&t);
    [CATransaction begin];[CATransaction setDisableActions:YES];
    _liveInk.frame=_canvas.bounds;
    _liveInk.fillColor=VNStrokeColor(@{@"color":@(_colorIndex),@"marker":@(_tool==VNHighlighter)}).CGColor;
    _liveInk.path=screen;
    if(_outputCanvas){CGRect ov=_outputCanvas.viewport;CGSize os=_outputCanvas.bounds.size;
        CGFloat ox=os.width/ov.size.width,oy=os.height/ov.size.height;
        CGAffineTransform ot=CGAffineTransformMake(ox,0,0,oy,-ov.origin.x*ox,-ov.origin.y*oy);
        CGPathRef op=CGPathCreateCopyByTransformingPath(outline,&ot);
        _outputInk.frame=_outputCanvas.bounds;_outputInk.fillColor=_liveInk.fillColor;_outputInk.path=op;CGPathRelease(op);
    }
    [CATransaction commit];CGPathRelease(screen);CGPathRelease(outline);
}
- (void)undo {if(!_undo.count||_drawing)return;[_redo addObject:[_strokes copy]];_strokes=[_undo.lastObject mutableCopy];[_undo removeLastObject];[self rebuild];[self scheduleInkSave];}
- (void)redo {if(!_redo.count||_drawing)return;[_undo addObject:[_strokes copy]];_strokes=[_redo.lastObject mutableCopy];[_redo removeLastObject];[self rebuild];[self scheduleInkSave];}
- (void)goToPage:(NSUInteger)n {
    if(_drawing||n<1||n>_pageCount||n==_pageNumber||![self save])return;
    if(![self inkForKey:_pageOrder[n-1]]){[self alert:@"Could not read destination page."];return;}
    _pageNumber=n;[self loadPage];[self save];
}
- (void)previous {[self goToPage:_pageNumber-1];}
- (void)next {[self goToPage:_pageNumber+1];}
- (void)insertPage:(BOOL)duplicate {
    if(_drawing||![self save])return;
    NSString *key=NSUUID.UUID.UUIDString;NSUInteger index=_pageNumber;
    NSArray *ink=duplicate?[_strokes copy]:@[];
    NSError *error=nil;
    if(![self writeJSON:ink to:[self inkURL:key folder:_folder] error:&error]){[self alert:error.localizedDescription];return;}
    [_pageOrder insertObject:key atIndex:index];
    if(duplicate&&_pdfPages[self.pageKey])_pdfPages[key]=_pdfPages[self.pageKey];
    _pages[key]=ink;_pageCount=_pageOrder.count;_pageNumber=index+1;[self loadPage];[self save];
}
- (void)addPage {[self insertPage:NO];}
- (void)movePage:(NSInteger)delta {
    NSInteger dest=(NSInteger)_pageNumber+delta;
    if(_drawing||dest<1||dest>(NSInteger)_pageCount||![self save])return;
    NSString *key=self.pageKey;[_pageOrder removeObjectAtIndex:_pageNumber-1];[_pageOrder insertObject:key atIndex:dest-1];_pageNumber=dest;
    _pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)_pageNumber,(unsigned long)_pageCount];[self save];
}
- (void)deletePage {
    if(_pageCount<=1||_drawing)return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Delete this page?" message:@"The stored ink file is retained for recovery." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){
        if(![self save])return;
        NSString *key=self.pageKey;[_pageOrder removeObject:key];[_pdfPages removeObjectForKey:key];[_pages removeObjectForKey:key];
        _pageCount=_pageOrder.count;_pageNumber=MIN(_pageNumber,_pageCount);[self loadPage];[self save];
    }]];[self presentViewController:a animated:YES completion:nil];
}
- (void)pageActions {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Page actions" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Insert blank after" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self insertPage:NO];}]];
    [a addAction:[UIAlertAction actionWithTitle:@"Duplicate" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self insertPage:YES];}]];
    if(_pageNumber>1)[a addAction:[UIAlertAction actionWithTitle:@"Move earlier" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self movePage:-1];}]];
    if(_pageNumber<_pageCount)[a addAction:[UIAlertAction actionWithTitle:@"Move later" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self movePage:1];}]];
    if(_pageCount>1)[a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){[self deletePage];}]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)showList:(VNList *)list {
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)pageList {
    if(_drawing||![self save])return;
    VNList *list=[VNList new];list.title=_title;NSMutableArray *names=[NSMutableArray arrayWithObject:@"＋ Insert blank page after current"];
    for(NSUInteger i=0;i<_pageOrder.count;i++)[names addObject:[NSString stringWithFormat:@"%@Page %lu · %@",i+1==_pageNumber?@"✓  ":@"",(unsigned long)i+1,_pdfPages[_pageOrder[i]]?@"PDF":@"Blank"]];
    list.names=names;__weak VNEditor *weak=self;
    list.selected=^(NSUInteger i){if(!i)[weak addPage];else [weak goToPage:i];};
    list.manage=^(NSUInteger i){VNEditor *e=weak;if(!e)return;if(!i){[e addPage];return;}[e goToPage:i];if(e->_pageNumber==i)[e pageActions];};
    [self showList:list];
}
- (UIScreen *)externalScreen {
    for(UIScreen *screen in UIScreen.screens)if(screen!=UIScreen.mainScreen)return screen;
    return nil;
}
- (void)stopOutput {
    _outputCanvas.paused=YES;_outputWindow.hidden=YES;_outputWindow.rootViewController=nil;
    _outputInk=nil;_outputCanvas=nil;_outputBase=nil;_outputWindow=nil;_outputPreviewRevision=0;
    _presenting=NO;[_presentButton setTitle:@"Present" forState:UIControlStateNormal];
}
- (void)prepareOutputPage {
    if(!_outputCanvas)return;
    NSError *error=nil;
    // Separate PDF preparation resources for the two camera drivers.
    _outputBase=[[NFIndependentPage alloc] initWithDevice:_outputCanvas.device bounds:_model paper:UIColor.whiteColor.CGColor PDFPage:[self currentPDFPage] ink:@[] error:&error];
    _outputInk.path=NULL;_outputPreviewRevision=0;
    if(!_outputBase){[self stopOutput];[self alert:error.localizedDescription?:@"Could not prepare external display."];}
}
- (void)syncOutputCamera {
    if(!_outputCanvas||CGRectIsEmpty(_model))return;
    CGSize size=_outputCanvas.bounds.size;if(size.width<=0||size.height<=0)return;
    CGRect v=_canvas.viewport;
    CGFloat w=MIN(v.size.width,_model.size.width),h=w*size.height/size.width;
    CGFloat x=CGRectGetMidX(v)-w/2;
    CGFloat localTop=MAX(100,CGRectGetMaxY(_toolbar.frame)+8);
    CGFloat y=v.origin.y+localTop*v.size.height/MAX(1,_canvas.bounds.size.height);
    x=MAX(CGRectGetMinX(_model),MIN(x,CGRectGetMaxX(_model)-w));
    y=h>=_model.size.height?CGRectGetMidY(_model)-h/2:MAX(CGRectGetMinY(_model),MIN(y,CGRectGetMaxY(_model)-h));
    _outputCanvas.viewport=CGRectMake(x,y,w,h);
}
- (void)startOutput {
    UIScreen *screen=[self externalScreen];
    if(!screen){[self alert:@"Connect an external display or AirPlay receiver first."];return;}
    // HDMI contract: prefer a physical 1920x1080 mode, with full display bounds, matching the existing Noteful presenter.
    for(UIScreenMode *mode in screen.availableModes){
        if(mode.size.width==1920&&mode.size.height==1080){if(screen.currentMode!=mode)screen.currentMode=mode;break;}
    }
    screen.overscanCompensation=UIScreenOverscanCompensationNone;
    _outputWindow=[[UIWindow alloc] initWithFrame:screen.bounds];_outputWindow.screen=screen;_outputWindow.frame=screen.bounds;
    UIViewController *controller=[UIViewController new];controller.view.backgroundColor=UIColor.blackColor;
    _outputWindow.rootViewController=controller;
    _outputCanvas=[[NFVectorCameraView alloc] initWithFrame:controller.view.bounds device:_canvas.device];
    if(!_outputCanvas){[self stopOutput];[self alert:@"External Metal output unavailable."];return;}
    _outputCanvas.autoresizingMask=UIViewAutoresizingNone;
    _outputCanvas.userInteractionEnabled=NO;_outputCanvas.preferredFramesPerSecond=MIN(60,screen.maximumFramesPerSecond);
    [controller.view addSubview:_outputCanvas];_outputInk=[CAShapeLayer layer];[_outputCanvas.layer addSublayer:_outputInk];
    __weak VNEditor *weak=self;
    _outputCanvas.didPresentFrame=^(uint64_t rev,CFTimeInterval cameraTime,CFTimeInterval presented){
        (void)cameraTime;VNEditor *e=weak;if(e&&presented>0&&e->_outputPreviewRevision&&rev>=e->_outputPreviewRevision&&!e->_drawing){e->_outputInk.path=NULL;e->_outputPreviewRevision=0;}
    };
    _outputWindow.hidden=NO;[controller.view layoutIfNeeded];[self layoutOutput];
    _presenting=YES;[_presentButton setTitle:@"Stop" forState:UIControlStateNormal];
    [self prepareOutputPage];[self rebuild];[self syncOutputCamera];
}
- (void)layoutOutput {
    if(!_outputCanvas||!_outputWindow)return;
    CGRect b=_outputWindow.rootViewController.view.bounds;
    CGFloat w=MIN(b.size.width,b.size.height*16.0/9.0),h=w*9.0/16.0;
    if(w<=0||h<=0)return;
    // Preserve aspect ratio even when a receiver reports asymmetric overscan insets.
    _outputCanvas.frame=CGRectMake(CGRectGetMidX(b)-w/2,CGRectGetMidY(b)-h/2,w,h);
    [self syncOutputCamera];
}
- (void)displayChanged:(NSNotification *)note {
    (void)note;if(!_presenting)return;
    if(![self externalScreen]||_outputWindow.screen!=[self externalScreen]){[self stopOutput];return;}
    _outputWindow.frame=_outputWindow.screen.bounds;[_outputWindow layoutIfNeeded];[self layoutOutput];
}
- (void)togglePresenter {
    if(_drawing)return;if(_presenting)[self stopOutput];else [self startOutput];
}
- (void)importPDF {
    UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePDF] asCopy:YES];
    picker.delegate=self;picker.allowsMultipleSelection=NO;[self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;if(!urls.count)return;NSURL *url=urls.firstObject;BOOL access=[url startAccessingSecurityScopedResource];
    [self newNotebook:url];if(access)[url stopAccessingSecurityScopedResource];
}
- (void)renameFolder:(NSURL *)folder {
    if(![self save])return;
    NSURL *url=[folder URLByAppendingPathComponent:@"notes.json"];
    NSData *raw=[NSData dataWithContentsOfURL:url];NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if(![d isKindOfClass:NSDictionary.class])return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Rename notebook" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=d[@"title"];}];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        NSString *name=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!name.length)return;
        NSMutableDictionary *manifest=[d mutableCopy];manifest[@"title"]=name;NSError *error=nil;
        if([self writeJSON:manifest to:url error:&error]){if([folder isEqual:_folder])_title=name;}else [self alert:error.localizedDescription];
    }]];[self presentViewController:a animated:YES completion:nil];
}
- (void)notebookActions:(NSURL *)folder {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Notebook actions" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self renameFolder:folder];}]];
    if(![folder isEqual:_folder])[a addAction:[UIAlertAction actionWithTitle:@"Move to Trash" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){
        UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"Move notebook to Trash?" message:@"Its files will remain in the hidden Trash folder." preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Move" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *y){
            NSURL *trash=[_root URLByAppendingPathComponent:@".Trash" isDirectory:YES];NSError *error=nil;
            if(![NSFileManager.defaultManager createDirectoryAtURL:trash withIntermediateDirectories:YES attributes:nil error:&error]||![NSFileManager.defaultManager moveItemAtURL:folder toURL:[trash URLByAppendingPathComponent:folder.lastPathComponent] error:&error])[self alert:error.localizedDescription];
        }]];[self presentViewController:confirm animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)library {
    if(_drawing||![self save])return;
    NSArray *folders=[NSFileManager.defaultManager contentsOfDirectoryAtURL:_root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSMutableArray *records=[NSMutableArray array];
    for(NSURL *folder in folders){
        NSData *raw=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"notes.json"]];
        NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
        if(![d isKindOfClass:NSDictionary.class])continue;
        [records addObject:@{@"url":folder,@"title":[d[@"title"] isKindOfClass:NSString.class]?d[@"title"]:@"Notebook"}];
    }
    [records sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"title"] localizedStandardCompare:b[@"title"]];}];
    VNList *list=[VNList new];list.title=@"Notebooks";NSMutableArray *names=[NSMutableArray arrayWithObjects:@"＋ New notebook",@"＋ Import PDF",nil];
    for(NSDictionary *d in records)[names addObject:[NSString stringWithFormat:@"%@%@",[d[@"url"] isEqual:_folder]?@"✓  ":@"",d[@"title"]]];
    list.names=names;__weak VNEditor *weak=self;
    list.selected=^(NSUInteger i){if(!i)[weak newNotebook:nil];else if(i==1)[weak importPDF];else [weak openFolder:records[i-2][@"url"]];};
    list.manage=^(NSUInteger i){if(!i)[weak newNotebook:nil];else if(i==1)[weak importPDF];else [weak notebookActions:records[i-2][@"url"]];};
    [self showList:list];
}
@end
@interface VNApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation VNApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)app;(void)options;
    self.window=[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController=[VNEditor new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(VNApp.class));}}
