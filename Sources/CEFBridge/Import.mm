#import "SuyeBridge.h"
#include <libxml/HTMLparser.h>
#include <sqlite3.h>
#include <cstring>

static NSError *ImportError(NSString *message) { return [NSError errorWithDomain:@"Suye.Import" code:1 userInfo:@{NSLocalizedDescriptionKey:message}]; }
static NSString *XMLText(xmlNode *node) {
  xmlChar *raw=xmlNodeGetContent(node); NSString *value=raw?[NSString stringWithUTF8String:(char *)raw]:@"";
  if(raw)xmlFree(raw); return value?:@"";
}
static NSDictionary *BookmarkRow(NSString *title,NSString *url,NSArray *path) {
  return @{@"title":title?:@"",@"url":url?:@"",@"folder":[path componentsJoinedByString:@"/"],@"path":path};
}
static void WalkBookmarks(xmlNode *node,NSArray *path,NSMutableArray *rows,NSString *__strong *pending,bool includeFolders,NSUInteger depth=0) {
  if(depth>64)return;
  for(xmlNode *item=node;item;item=item->next){
    if(item->type!=XML_ELEMENT_NODE)continue;
    NSString *name=[[NSString stringWithUTF8String:(char *)item->name] lowercaseString];
    if([name isEqualToString:@"h3"]){*pending=XMLText(item);continue;}
    if([name isEqualToString:@"a"]){
      xmlChar *href=xmlGetProp(item,(xmlChar *)"href");
      if(href){NSString *url=[NSString stringWithUTF8String:(char *)href];
        if([@[@"https",@"http",@"file"] containsObject:[NSURL URLWithString:url].scheme.lowercaseString]) [rows addObject:BookmarkRow(XMLText(item),url,path)];
        xmlFree(href);
      }
    }else {
      NSArray *next=path;
      if([name isEqualToString:@"dl"]){
        if((*pending).length){next=[path arrayByAddingObject:*pending];if(includeFolders)[rows addObject:BookmarkRow(*pending,@"",next)];*pending=@"";}
        NSString *nested=@"";WalkBookmarks(item->children,next,rows,&nested,includeFolders,depth+1);
      }else WalkBookmarks(item->children,next,rows,pending,includeFolders,depth+1);
    }
  }
}
static void WalkJSON(id node,NSArray *path,NSMutableArray *rows,bool includeFolders,NSUInteger depth=0) {
  if(depth>64||![node isKindOfClass:NSDictionary.class])return;
  NSDictionary *entry=node;
  if([entry[@"type"] isEqual:@"url"]){
    NSString *url=entry[@"url"];
    if([url isKindOfClass:NSString.class]&&[@[@"http",@"https",@"file"] containsObject:[NSURL URLWithString:url].scheme.lowercaseString])
      [rows addObject:BookmarkRow([entry[@"name"] isKindOfClass:NSString.class]?entry[@"name"]:url,url,path)];
  }else if([entry[@"children"] isKindOfClass:NSArray.class]){
    NSString *name=[entry[@"name"] isKindOfClass:NSString.class]?entry[@"name"]:@"";
    NSArray *next=name.length?[path arrayByAddingObject:name]:path;
    if(includeFolders&&name.length)[rows addObject:BookmarkRow(name,@"",next)];
    for(id child in entry[@"children"])WalkJSON(child,next,rows,includeFolders,depth+1);
  }
}
static sqlite3 *ReadDatabase(NSString *path,NSError **error) {
  sqlite3 *source=nullptr,*snapshot=nullptr;
  if(sqlite3_open_v2(path.UTF8String,&source,SQLITE_OPEN_READONLY,nullptr)!=SQLITE_OK){if(error)*error=ImportError(@"Cannot open browser database. Check access and quit the source browser before retrying.");if(source)sqlite3_close(source);return nullptr;}
  sqlite3_busy_timeout(source,1500);
  if(sqlite3_open(":memory:",&snapshot)!=SQLITE_OK){sqlite3_close(source);if(snapshot)sqlite3_close(snapshot);if(error)*error=ImportError(@"Cannot create import snapshot.");return nullptr;}
  sqlite3_backup *backup=sqlite3_backup_init(snapshot,"main",source,"main");
  int result=backup?sqlite3_backup_step(backup,-1):SQLITE_ERROR;
  if(backup)sqlite3_backup_finish(backup);sqlite3_close(source);
  if(result!=SQLITE_DONE){sqlite3_close(snapshot);if(error)*error=ImportError(@"Browser data is busy or unreadable. Quit the source browser and retry.");return nullptr;}
  return snapshot;
}
static void WalkSafari(id node,NSArray *path,NSMutableArray *rows,NSUInteger depth,bool includeFolders) {
  if(depth>64||![node isKindOfClass:NSDictionary.class])return;
  NSDictionary *entry=node;
  if([entry[@"WebBookmarkType"] isEqual:@"WebBookmarkTypeLeaf"]){
    NSString *url=entry[@"URLString"];
    if([url isKindOfClass:NSString.class]&&[@[@"http",@"https",@"file"] containsObject:[NSURL URLWithString:url].scheme.lowercaseString]){
      id title=[entry[@"URIDictionary"] isKindOfClass:NSDictionary.class]?entry[@"URIDictionary"][@"title"]:nil;
      [rows addObject:BookmarkRow([title isKindOfClass:NSString.class]?title:url,url,path)];
    }
  }else if([entry[@"Children"] isKindOfClass:NSArray.class]){
    NSString *name=[entry[@"Title"] isKindOfClass:NSString.class]?entry[@"Title"]:@"";
    NSArray *next=name.length?[path arrayByAddingObject:name]:path;
    if(includeFolders&&name.length)[rows addObject:BookmarkRow(name,@"",next)];
    for(id child in entry[@"Children"])WalkSafari(child,next,rows,depth+1,includeFolders);
  }
}
static NSArray<NSDictionary *> *ReadPlacesBookmarks(NSString *path,NSError **error) {
  sqlite3 *db=ReadDatabase(path,error);if(!db)return nil;
  sqlite3_stmt *query=nullptr;
  if(sqlite3_prepare_v2(db,"SELECT id,parent,title FROM moz_bookmarks WHERE type=2",-1,&query,nullptr)!=SQLITE_OK){sqlite3_close(db);if(error)*error=ImportError(@"This bookmarks database is not supported.");return nil;}
  NSMutableDictionary *folders=[NSMutableDictionary dictionary];int status;
  while((status=sqlite3_step(query))==SQLITE_ROW){
    const char *title=(const char *)sqlite3_column_text(query,2);
    folders[@(sqlite3_column_int64(query,0))]=@{@"parent":@(sqlite3_column_int64(query,1)),@"title":title?([NSString stringWithUTF8String:title]?:@""):@""};
  }
  sqlite3_finalize(query);query=nullptr;
  if(status!=SQLITE_DONE||sqlite3_prepare_v2(db,"SELECT b.parent,COALESCE(b.title,p.title,p.url),p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk=p.id WHERE b.type=1 ORDER BY b.parent,b.position",-1,&query,nullptr)!=SQLITE_OK){if(query)sqlite3_finalize(query);sqlite3_close(db);if(error)*error=ImportError(@"Cannot read Firefox or Zen bookmarks.");return nil;}
  NSMutableArray *rows=[NSMutableArray array];
  while((status=sqlite3_step(query))==SQLITE_ROW){
    const char *raw=(const char *)sqlite3_column_text(query,2),*title=(const char *)sqlite3_column_text(query,1);if(!raw)continue;
    NSString *url=[NSString stringWithUTF8String:raw];if(![@[@"http",@"https",@"file"] containsObject:[NSURL URLWithString:url].scheme.lowercaseString])continue;
    NSMutableArray *parts=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];NSNumber *parent=@(sqlite3_column_int64(query,0));
    for(NSUInteger depth=0;depth<64&&folders[parent]&&![seen containsObject:parent];++depth){
      [seen addObject:parent];NSDictionary *folder=folders[parent];if([folder[@"title"] length])[parts insertObject:folder[@"title"] atIndex:0];parent=folder[@"parent"];
    }
    [rows addObject:@{@"url":url,@"title":title?([NSString stringWithUTF8String:title]?:url):url,@"folder":[parts componentsJoinedByString:@"/"]}];
  }
  sqlite3_finalize(query);sqlite3_close(db);
  if(status!=SQLITE_DONE){if(error)*error=ImportError(@"Bookmarks reading failed; no records were imported.");return nil;}return rows;
}
static void WalkPlacesItems(NSNumber *parent,NSArray *path,NSDictionary *children,NSMutableArray *rows,NSMutableSet *seen,NSUInteger depth) {
  if(depth>64||[seen containsObject:parent])return;
  [seen addObject:parent];
  for(NSDictionary *item in children[parent]) {
    NSString *title=item[@"title"];
    if([item[@"type"] intValue]==2) {
      NSArray *next=title.length?[path arrayByAddingObject:title]:path;
      if(title.length)[rows addObject:BookmarkRow(title,@"",next)];
      WalkPlacesItems(item[@"id"],next,children,rows,seen,depth+1);
    }else {
      NSString *url=item[@"url"];
      if([@[@"https",@"http",@"file"] containsObject:[NSURL URLWithString:url].scheme.lowercaseString]) [rows addObject:BookmarkRow(title.length?title:url,url,path)];
    }
  }
  [seen removeObject:parent];
}
static NSArray<NSDictionary *> *ReadPlacesItems(NSString *path,NSError **error) {
  sqlite3 *db=ReadDatabase(path,error);if(!db)return nil;
  sqlite3_stmt *query=nullptr;
  const char *sql="SELECT b.id,b.parent,b.type,COALESCE(b.title,p.title,''),COALESCE(p.url,'') FROM moz_bookmarks b LEFT JOIN moz_places p ON b.fk=p.id WHERE b.type IN (1,2) ORDER BY b.parent,b.position";
  if(sqlite3_prepare_v2(db,sql,-1,&query,nullptr)!=SQLITE_OK){sqlite3_close(db);if(error)*error=ImportError(@"Cannot read Firefox or Zen bookmarks.");return nil;}
  NSMutableDictionary *children=[NSMutableDictionary dictionary];NSMutableSet *ids=[NSMutableSet set];int status;
  while((status=sqlite3_step(query))==SQLITE_ROW) {
    NSNumber *id=@(sqlite3_column_int64(query,0)),*parent=@(sqlite3_column_int64(query,1));
    const char *title=(const char*)sqlite3_column_text(query,3),*url=(const char*)sqlite3_column_text(query,4);
    NSDictionary *item=@{@"id":id,@"type":@(sqlite3_column_int(query,2)),@"title":title?([NSString stringWithUTF8String:title]?:@""):@"",@"url":url?([NSString stringWithUTF8String:url]?:@""):@""};
    if(!children[parent])children[parent]=[NSMutableArray array];[children[parent] addObject:item];[ids addObject:id];
  }
  sqlite3_finalize(query);sqlite3_close(db);
  if(status!=SQLITE_DONE){if(error)*error=ImportError(@"Bookmarks reading failed; no records were imported.");return nil;}
  NSMutableArray *rows=[NSMutableArray array];
  for(NSNumber *parent in [[children allKeys] sortedArrayUsingSelector:@selector(compare:)])if(![ids containsObject:parent])WalkPlacesItems(parent,@[],children,rows,[NSMutableSet set],0);
  return rows;
}
static NSArray<NSDictionary *> *ReadBookmarkData(NSString *path,NSError **error,bool includeFolders) {
  NSFileHandle *file=[NSFileHandle fileHandleForReadingAtPath:path];NSData *header=[file readDataOfLength:16];[file closeFile];
  if(header.length==16&&memcmp(header.bytes,"SQLite format 3\0",16)==0)return includeFolders?ReadPlacesItems(path,error):ReadPlacesBookmarks(path,error);
  NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error]; if(!data)return nil;
  if(data.length>100*1024*1024){if(error)*error=ImportError(@"Bookmark file exceeds 100 MB.");return nil;}
  NSMutableArray *rows=[NSMutableArray array];
  id plist=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil];
  if([plist isKindOfClass:NSDictionary.class]&&[plist[@"Children"] isKindOfClass:NSArray.class]){WalkSafari(plist,@[],rows,0,includeFolders);return rows;}
  id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  if([json isKindOfClass:NSDictionary.class]&&[json[@"roots"] isKindOfClass:NSDictionary.class]){
    for(NSString *key in @[@"bookmark_bar",@"other",@"synced"])if(json[@"roots"][key])WalkJSON(json[@"roots"][key],@[],rows,includeFolders);
    return rows;
  }else{
    htmlDocPtr doc=htmlReadMemory((const char *)data.bytes,(int)data.length,NULL,NULL,HTML_PARSE_NONET|HTML_PARSE_NOERROR|HTML_PARSE_NOWARNING);
    if(doc){NSString *pending=@"";WalkBookmarks(xmlDocGetRootElement(doc),@[],rows,&pending,includeFolders);xmlFreeDoc(doc);}
  }
  if(!rows.count){if(error)*error=ImportError(@"No supported bookmarks found. Choose an exported bookmarks HTML file or a Chromium Bookmarks JSON file.");return nil;}
  return rows;
}
NSArray<NSDictionary *> *PBReadBookmarks(NSString *path,NSError **error) { return ReadBookmarkData(path,error,false); }
NSArray<NSDictionary *> *PBReadBookmarkItems(NSString *path,NSError **error) { return ReadBookmarkData(path,error,true); }
NSArray<NSDictionary *> *PBReadHistory(NSString *path,NSError **error) {
  sqlite3 *snapshot=ReadDatabase(path,error);if(!snapshot)return nil;
  int result=SQLITE_OK;
  const char *queries[]={
    "SELECT u.url,u.title,v.visit_time/1000000.0-11644473600 FROM visits v JOIN urls u ON v.url=u.id ORDER BY v.visit_time DESC",
    "SELECT p.url,p.title,v.visit_date/1000000.0 FROM moz_historyvisits v JOIN moz_places p ON v.place_id=p.id ORDER BY v.visit_date DESC",
    "SELECT i.url,v.title,v.visit_time+978307200 FROM history_visits v JOIN history_items i ON v.history_item=i.id ORDER BY v.visit_time DESC"
  };
  sqlite3_stmt *statement=nullptr;
  for(const char *query:queries){if(sqlite3_prepare_v2(snapshot,query,-1,&statement,nullptr)==SQLITE_OK)break;if(statement)sqlite3_finalize(statement);statement=nullptr;}
  if(!statement){sqlite3_close(snapshot);if(error)*error=ImportError(@"This history format is not supported.");return nil;}
  NSMutableArray *rows=[NSMutableArray array];
  while((result=sqlite3_step(statement))==SQLITE_ROW){
    const char *url=(const char *)sqlite3_column_text(statement,0),*title=(const char *)sqlite3_column_text(statement,1);
    if(!url)continue;NSString *address=[NSString stringWithUTF8String:url];
    if(![@[@"https",@"http"] containsObject:[NSURL URLWithString:address].scheme.lowercaseString])continue;
    [rows addObject:@{@"url":address,@"title":title?([NSString stringWithUTF8String:title]?:address):address,@"time":@(sqlite3_column_double(statement,2))}];
  }
  sqlite3_finalize(statement);sqlite3_close(snapshot);
  if(result!=SQLITE_DONE){if(error)*error=ImportError(@"History reading failed; no records were imported.");return nil;}
  return rows;
}
