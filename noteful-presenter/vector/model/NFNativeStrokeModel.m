#import "NFNativeStrokeModel.h"
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/mach.h>
#import <mach/vm_map.h>
#import <math.h>
#import <stdint.h>
#import <string.h>

@interface NFNativeStroke ()
@property(nonatomic,readwrite) int64_t strokeID,timestamp,zPosition;
@property(nonatomic,readwrite) CGRect bounds;
@property(nonatomic,readwrite,strong) NSData *points,*thickness,*opacity,*styleBytes,*segmentErasures;
@property(nonatomic,readwrite,strong) NSArray *maskPaths;
@property(nonatomic,readwrite) double baseThickness,baseOpacity;
@property(nonatomic,readwrite) NSUInteger erasureCount;
@property(nonatomic,readwrite) BOOL hasMask;
@end
@implementation NFNativeStroke
@end
@interface NFNativePageGeometry ()
@property(nonatomic,readwrite,strong) NSArray<NFNativeStroke *> *strokes;
@property(nonatomic,readwrite) NSUInteger nonStrokeCount;
@end
@implementation NFNativePageGeometry
@end

// The ARM64 Swift self register is x20, not a C argument register.
// 0x10095933c..348 passes x0=DrawingLayersRep, x1=0, x20=PageRep.
// 0x10122c23c returns an owned native array (count at +16).
extern void *NFNativeSorted(void *fn, void *selfValue, void *layers);
__asm__(".text\n.p2align 2\n.private_extern _NFNativeSorted\n"
"_NFNativeSorted:\n"
"stp x20,x30,[sp,#-16]!\n"
"mov x16,x0\nmov x20,x1\nmov x0,x2\nmov x1,#0\nblr x16\n"
"ldp x20,x30,[sp],#16\nret\n");

static BOOL safeRead(const void *p,void *out,size_t bytes){
    if(!p||!out||!bytes)return NO;
    vm_size_t got=0;
    kern_return_t kr=vm_read_overwrite(mach_task_self(),(vm_address_t)p,(vm_size_t)bytes,(vm_address_t)out,&got);
    return kr==KERN_SUCCESS&&got==bytes;
}
static BOOL getPtr(const void *p,uintptr_t *out){return safeRead(p,out,sizeof(*out));}
static BOOL matchesObject(void *p,uintptr_t expected){
    uintptr_t isa=0;return p&&getPtr(p,&isa)&&isa==expected;
}
static BOOL checkBuild(uintptr_t slide){
    const struct mach_header_64 *h=(const struct mach_header_64 *)_dyld_get_image_header(0);
    if(!h||h->magic!=MH_MAGIC_64||h->cputype!=CPU_TYPE_ARM64||h->sizeofcmds>1024*1024)return NO;
    const uint8_t uuid[16]={0xa9,0x25,0xc8,0x99,0x7c,0x7b,0x3c,0xac,0x9f,0xa6,0x64,0xa3,0x7c,0x3a,0xfe,0x8d};
    const uint8_t *p=(const uint8_t *)(h+1),*end=p+h->sizeofcmds;BOOL found=NO;
    for(uint32_t i=0;i<h->ncmds;i++){
        if((size_t)(end-p)<sizeof(struct load_command))return NO;
        const struct load_command *cmd=(const struct load_command *)p;
        if(cmd->cmdsize<sizeof(*cmd)||(size_t)(end-p)<cmd->cmdsize)return NO;
        if(cmd->cmd==LC_UUID&&cmd->cmdsize>=sizeof(struct uuid_command))found=!memcmp(((const struct uuid_command *)p)->uuid,uuid,16);
        p+=cmd->cmdsize;
    }
    if(!found)return NO;
    const uintptr_t addr[]={0x10122c23c,0x10122c258,0x100959344,0x100959694,0x10138df1c};
    const uint32_t words[]={0xd10283ff,0xaa1403f8,0x94234bbe,0xa940711b,0xd0003530};
    for(unsigned i=0;i<sizeof(addr)/sizeof(addr[0]);i++){
        uint32_t word=0;if(!safeRead((void *)(addr[i]+slide),&word,4)||word!=words[i])return NO;
    }
    // Confirm class field offset vectors directly against loaded metadata.
    const uint64_t strokeOffsets[]={0x10,0x18,0x20,0x28,0x30,0x38,0x40,0x48,0x50,0x58,0x60,0x88,0xa8,0xc8,0xd0,0xd8,0xe0,0xe2,0xe8};
    uint64_t got[19];
    return safeRead((void *)(0x101b807e8+slide+80),got,sizeof(got))&&!memcmp(got,strokeOffsets,sizeof(got));
}
typedef struct {uintptr_t isa,refcounts;uint64_t count,capacityFlags;} NFArrayHeader;
static BOOL arrayHeader(uintptr_t p,size_t stride,NSUInteger max,NFArrayHeader *h){
    if(!p||(p&7)||(p>>62)||!safeRead((void *)p,h,sizeof(*h)))return NO;
    return h->isa&&h->count<=max&&h->count<=(h->capacityFlags>>1)&&h->count<=SIZE_MAX/stride;
}
static NSData *arrayCopy(uintptr_t p,size_t stride,NSUInteger max,BOOL optional,BOOL *ok){
    if(!p&&optional){*ok=YES;return [NSData data];}
    NFArrayHeader h;
    if(!arrayHeader(p,stride,max,&h)){*ok=NO;return nil;}
    if(!h.count){*ok=YES;return [NSData data];}
    NSMutableData *d=[NSMutableData dataWithLength:h.count*stride];
    *ok=safeRead((void *)(p+32),d.mutableBytes,d.length);
    return *ok?[d copy]:nil;
}
static NSArray *copyMaskPaths(uintptr_t storage,BOOL *ok){
    *ok=NO;
    if(!storage){*ok=YES;return @[];}
    NSData *items=arrayCopy(storage,sizeof(uintptr_t),32768,NO,ok);
    if(!*ok)return nil;
    NSMutableArray *paths=[NSMutableArray arrayWithCapacity:items.length/sizeof(uintptr_t)];
    const uintptr_t *objects=items.bytes;
    for(NSUInteger i=0;i<items.length/sizeof(uintptr_t);i++){
        uintptr_t firstWord;
        const void *object=(const void *)objects[i];
        if(!getPtr(object,&firstWord)||!firstWord||CFGetTypeID(object)!=CGPathGetTypeID()){
            *ok=NO;return nil;
        }
        CGPathRef path=CGPathCreateCopy((CGPathRef)object);
        if(!path){*ok=NO;return nil;}
        [paths addObject:CFBridgingRelease(path)];
    }
    return [paths copy];
}
static BOOL finiteDoubles(NSData *d,double limit){
    const double *v=d.bytes;
    for(NSUInteger i=0;i<d.length/8;i++)if(!isfinite(v[i])||fabs(v[i])>limit)return NO;
    return YES;
}
static NFNativeStroke *copyStroke(void *object,NSString **reason,NSUInteger *totalBytes){
    // The native Stroke geometry fields are let fields; only ID is mutable.
    // The caller's owned sorted array pins the object during copying.
    uint8_t b[0xe8];if(!safeRead(object,b,sizeof(b))){if(reason)*reason=@"stroke storage unreadable";return nil;}
    uintptr_t points=0,thickness=0,opacity=0,erasures=0,mask=0;
    memcpy(&points,b+0x18,8);memcpy(&thickness,b+0x30,8);memcpy(&opacity,b+0x48,8);
    memcpy(&erasures,b+0x50,8);memcpy(&mask,b+0x58,8);
    BOOL ok=NO;
    NSData *p=arrayCopy(points,16,2000000,NO,&ok);if(!ok){if(reason)*reason=@"unsupported native point storage";return nil;}
    NSData *t=arrayCopy(thickness,8,2000000,YES,&ok);if(!ok){if(reason)*reason=@"unsupported thickness storage";return nil;}
    NSData *a=arrayCopy(opacity,8,2000000,YES,&ok);if(!ok){if(reason)*reason=@"unsupported opacity storage";return nil;}
    NSData *segments=arrayCopy(erasures,16,2000000,NO,&ok);
    if(!ok||!finiteDoubles(segments,1e8)){if(reason)*reason=@"unsupported erasure storage";return nil;}
    NSArray *paths=copyMaskPaths(mask,&ok);
    if(!ok){if(reason)*reason=@"unsupported stroke mask storage";return nil;}
    if(p.length%16||t.length%8||a.length%8||!finiteDoubles(p,1e8)||!finiteDoubles(t,1e6)||!finiteDoubles(a,1e6)){
        if(reason)*reason=@"invalid native geometry values";return nil;
    }
    NSUInteger added=p.length+t.length+a.length+segments.length;
    if(added>64u*1024u*1024u-*totalBytes){if(reason)*reason=@"native geometry budget exceeded";return nil;}
    *totalBytes+=added;
    NFNativeStroke *s=[NFNativeStroke new];int64_t idv,stamp,z;double bt,bo;CGRect bounds;
    memcpy(&idv,b+0x10,8);memcpy(&stamp,b+0xd0,8);memcpy(&z,b+0xd8,8);
    memcpy(&bt,b+0x20,8);memcpy(&bo,b+0x38,8);memcpy(&bounds,b+0x88,sizeof(bounds));
    if(!isfinite(bt)||!isfinite(bo)||!isfinite(bounds.origin.x)||!isfinite(bounds.origin.y)||!isfinite(bounds.size.width)||!isfinite(bounds.size.height)){
        if(reason)*reason=@"invalid stroke bounds/style";return nil;
    }
    s.strokeID=idv;s.timestamp=stamp;s.zPosition=z;s.bounds=bounds;s.points=p;s.thickness=t;s.opacity=a;
    s.baseThickness=bt;s.baseOpacity=bo;s.styleBytes=[NSData dataWithBytes:b+0x60 length:34];
    s.erasureCount=segments.length/16;s.segmentErasures=segments;
    s.hasMask=mask!=0;s.maskPaths=paths;return s;
}
NFNativePageGeometry *NFReadNativePageGeometry(void *pageRep,void *layersRep,NSString **reason){
    if(reason)*reason=nil;
    if(NSThread.isMainThread){if(reason)*reason=@"native model access requires native render queue";return nil;}
    uintptr_t slide=(uintptr_t)_dyld_get_image_vmaddr_slide(0);
    if(!checkBuild(slide)){if(reason)*reason=@"native binary/metadata signature mismatch";return nil;}
    if(!matchesObject(pageRep,0x101b7c670+slide)||!matchesObject(layersRep,0x101b7d940+slide)){
        if(reason)*reason=@"native snapshot type mismatch";return nil;
    }
    // Inputs are owned by caller, and native accessor locks its own cache.
    void *array=NFNativeSorted((void *)(0x10122c23c+slide),pageRep,layersRep);
    if(!array){if(reason)*reason=@"native sorted object accessor returned null";return nil;}
    void (*release)(void *)=(void(*)(void *))(0x10138df1c+slide);
    NFNativePageGeometry *result=nil;
    @try{
        NFArrayHeader h;
        if(!arrayHeader((uintptr_t)array,16,100000,&h)){if(reason)*reason=@"unsupported sorted-object array";return nil;}
        NSMutableData *objects=[NSMutableData dataWithLength:h.count*16];
        if(h.count&&!safeRead((uint8_t *)array+32,objects.mutableBytes,objects.length)){
            if(reason)*reason=@"sorted-object storage unreadable";return nil;
        }
        const uintptr_t *items=objects.bytes;
        NSMutableArray<NFNativeStroke *> *strokes=[NSMutableArray array];
        NSMutableSet<NSNumber *> *ids=[NSMutableSet set];NSUInteger other=0,totalBytes=0;
        for(NSUInteger i=0;i<h.count;i++){
            void *object=(void *)items[i*2];uintptr_t witness=items[i*2+1];
            if(!object||!witness){if(reason)*reason=@"invalid page-object existential";return nil;}
            if(!matchesObject(object,0x101b807e8+slide)){other++;continue;}
            NFNativeStroke *s=copyStroke(object,reason,&totalBytes);if(!s)return nil;
            NSNumber *key=@(s.strokeID);if([ids containsObject:key]){if(reason)*reason=@"duplicate stroke ID";return nil;}
            [ids addObject:key];[strokes addObject:s];
        }
        result=[NFNativePageGeometry new];result.strokes=[strokes copy];result.nonStrokeCount=other;
    }@finally{release(array);}
    return result;
}
