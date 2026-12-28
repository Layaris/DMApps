#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
int main(void) { @autoreleasepool {
  for (NSString *n in @[@"WorkflowKit", @"ContentKit", @"ActionKit", @"WorkflowUI", @"VoiceShortcutClient"]) {
    NSString *p=[NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@",n,n];
    printf("%s %p\n", n.UTF8String, dlopen(p.UTF8String, RTLD_NOW)); }
  unsigned c=0; Class *all=objc_copyClassList(&c); NSMutableArray *names=[NSMutableArray new];
  for (unsigned i=0;i<c;i++){ NSString *n=@(class_getName(all[i])); if([n containsString:@"Trigger"]&&([n containsString:@"WF"]||[n containsString:@"Workflow"])) [names addObject:n]; }
  [names sortUsingSelector:@selector(compare:)];
  for (NSString *n in names) { Class k=NSClassFromString(n); printf("== %s : %s\n", n.UTF8String, class_getName(class_getSuperclass(k)));
    if ([n containsString:@"Notif"]||[n containsString:@"Screenshot"]||[n isEqual:@"WFTrigger"]||[n containsString:@"Configured"]) {
      unsigned m=0; objc_property_t *ps=class_copyPropertyList(k,&m); for(unsigned j=0;j<m;j++) printf("  p %s %s\n",property_getName(ps[j]),property_getAttributes(ps[j]));
      Method *ms=class_copyMethodList(k,&m); for(unsigned j=0;j<m;j++) printf("  - %s\n",sel_getName(method_getName(ms[j])));
      ms=class_copyMethodList(object_getClass(k),&m); for(unsigned j=0;j<m;j++) printf("  + %s\n",sel_getName(method_getName(ms[j]))); }
    if ([n hasSuffix:@"Trigger"]) @try { id t=[[k alloc] init];
      for (NSString *s in @[@"serializedParameters",@"serializedRepresentation",@"localizedDescriptionWithConfigurationSummary",@"outputType"]) if([t respondsToSelector:NSSelectorFromString(s)]) printf("  %s = %s\n",s.UTF8String,[[[t performSelector:NSSelectorFromString(s)] description] UTF8String]);
      for (NSString *s in @[@"identifier",@"triggerIdentifier",@"localizedDisplayName",@"triggerOutputContentItemClass",@"outputContentItemClass"]) if([k respondsToSelector:NSSelectorFromString(s)]) printf("  +%s = %s\n",s.UTF8String,[[[k performSelector:NSSelectorFromString(s)] description] UTF8String]);
    } @catch (id e) { printf("  ! %s\n",[[e description] UTF8String]); } }
} return 0; }
