#include "ZipEngine.h"
#include <zlib.h>
#include <pthread.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <fcntl.h>
#include <unistd.h>
#include <fts.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdarg.h>
#include <sys/sysctl.h>
#include <strings.h>
#define MIB (1024ULL*1024ULL)

#define BLOCK (2u*1024u*1024u)
#define DICT 32768
#define MAXWORKERS 16
#define MAXQUEUE (2*MAXWORKERS)
#define U32MAX UINT32_MAX

typedef struct {
    char *path,*name;
    uint64_t size, offset, csize;
    uint32_t crc, mode, mtime;
    uint16_t date, clock, method;
    bool wide;
    unsigned weight;
    char *link;
} Entry;
typedef struct {
    Entry *e;
    unsigned char *input,*output;
    unsigned char *dict;
    unsigned dlen, len, olen;
    int first,last,done,failed;
    uint32_t crc;
    uint64_t cost, reserved;
} Job;
typedef struct {
    pthread_mutex_t lock;pthread_cond_t wake,done;
    Job *pending[MAXQUEUE]; unsigned head,count;int stop,level;
    pthread_t workers[MAXWORKERS];unsigned n, cpu_cap, target, running;
    unsigned peak_running;uint64_t work;
} Pool;
typedef struct {
    FILE *f; Entry *entries; size_t n,cap;
    uint64_t total,processed;
    sq_progress progress;sq_memory_pressure pressure;void *ctx;sq_metrics *metrics;
    char *err;size_t errcap; int failed,cancelled;
} State;

static int fail(State *s,const char *fmt,...) {
    if(!s->failed && !s->cancelled) {
        s->failed=1;va_list a;va_start(a,fmt);vsnprintf(s->err,s->errcap,fmt,a);va_end(a);
    } return -1;
}
static int ping(State*s,uint64_t total) {
    if(s->progress && !s->progress(s->ctx,s->processed,total)){s->cancelled=1;return -1;}return 0;
}
static int writeb(State*s,const void*b,size_t n){if(n && fwrite(b,1,n,s->f)!=n)return fail(s,"Cannot write archive: %s",strerror(errno));return 0;}
static int u16(State*s,uint16_t v){unsigned char b[2]={v,v>>8};return writeb(s,b,2);}
static int u32(State*s,uint32_t v){unsigned char b[4]={v,v>>8,v>>16,v>>24};return writeb(s,b,4);}
static int u64(State*s,uint64_t v){return u32(s,(uint32_t)v)||u32(s,(uint32_t)(v>>32));}
static uint64_t pos(State*s){off_t x=ftello(s->f);if(x<0){fail(s,"Cannot seek archive");return 0;}return (uint64_t)x;}
static int seekto(State*s,uint64_t o){if(o>INT64_MAX||fseeko(s->f,(off_t)o,SEEK_SET))return fail(s,"Cannot seek archive");return 0;}
static void dostime(Entry*e,time_t t){
    struct tm d; if(!localtime_r(&t,&d)||d.tm_year<80){e->date=33;e->clock=0;return;}
    if(d.tm_year>207){e->date=(127<<9)|(12<<5)|31;e->clock=(23<<11)|(59<<5)|29;return;}
    e->date=((d.tm_year-80)<<9)|((d.tm_mon+1)<<5)|d.tm_mday;
    e->clock=(d.tm_hour<<11)|(d.tm_min<<5)|(d.tm_sec/2);
}
static unsigned char *readlink_alloc(const char *p, uint64_t *size){
    size_t n=256;while(n<=1048576){unsigned char *b=malloc(n);if(!b)return NULL;ssize_t k=readlink(p,(char*)b,n);
    if(k<0){free(b);return NULL;}if((size_t)k<n){*size=k;return b;}free(b);n*=2;}errno=ENAMETOOLONG;return NULL;
}
static int add_entry(State*s,const char *path,const char*name,const struct stat *st){
    size_t len=strlen(name);bool dir=S_ISDIR(st->st_mode),link=S_ISLNK(st->st_mode);
    if(!dir&&!link&&!S_ISREG(st->st_mode)) return fail(s,"Unsupported file type: %s",path);
    if(!len||len+(dir?1:0)>UINT16_MAX)return fail(s,"ZIP name too long");
    if(s->n==s->cap){size_t cap=s->cap?2*s->cap:256;Entry *v=realloc(s->entries,cap*sizeof(*v));if(!v)return fail(s,"Out of memory");s->entries=v;s->cap=cap;}
    Entry*e=&s->entries[s->n++];memset(e,0,sizeof(*e));e->path=strdup(path);e->name=malloc(len+2);
    if(!e->path||!e->name)return fail(s,"Out of memory");
    memcpy(e->name,name,len);if(dir)e->name[len++]='/';e->name[len]=0;
    e->mode=st->st_mode;e->mtime=(uint32_t)(st->st_mtime<0?0:st->st_mtime>UINT32_MAX?UINT32_MAX:st->st_mtime);
    dostime(e,st->st_mtime);
    if(link){e->link=(char*)readlink_alloc(path,&e->size);if(!e->link)return fail(s,"Cannot read link: %s",path);}
    else if(!dir)e->size=(uint64_t)st->st_size;
    if(UINT64_MAX-s->total<e->size)return fail(s,"Archive too large");s->total+=e->size;return 0;
}
static int scan(State*s,const char*const*paths,int count){
    for(int i=0;i<count;i++){
        if(ping(s,0))return -1;
        char *root=strdup(paths[i]);if(!root)return fail(s,"Out of memory");
        size_t len=strlen(root);while(len>1&&root[len-1]=='/')root[--len]=0;
        const char*base=strrchr(root,'/');base=base?base+1:root;
        if(!*base||!strcmp(base,".")||!strcmp(base,"..")){free(root);return fail(s,"Select files or folders, not the volume root");}
        for(int j=0;j<i;j++){const char *other=strrchr(paths[j],'/');other=other?other+1:paths[j];if(!strcmp(base,other)){free(root);return fail(s,"Selected items have identical names");}}
        char *argv[]={root,NULL};FTS *fts=fts_open(argv,FTS_PHYSICAL|FTS_NOCHDIR,NULL);
        if(!fts){free(root);return fail(s,"Cannot scan selected files: %s",strerror(errno));}
        FTSENT*n;int rc=0;errno=0;
        while((n=fts_read(fts))!=NULL){
            if(n->fts_info==FTS_DP)continue;
            if(n->fts_info==FTS_DNR||n->fts_info==FTS_ERR||n->fts_info==FTS_NS||n->fts_info==FTS_DC){rc=fail(s,"Cannot read %s",n->fts_path);break;}
            if((s->n&255)==0&&ping(s,0)){rc=-1;break;}
            const char *suffix=n->fts_path+len;
            size_t k=strlen(base)+strlen(suffix)+1;char *name=malloc(k);if(!name){rc=fail(s,"Out of memory");break;}
            snprintf(name,k,"%s%s",base,suffix);rc=add_entry(s,n->fts_path,name,n->fts_statp);free(name);if(rc)break;
            errno=0;
        }
        if(!rc&&errno)rc=fail(s,"Cannot scan folder: %s",strerror(errno));
        fts_close(fts);free(root);if(rc)return -1;
    }return 0;
}
static void free_job(Job*j){if(j){if(j->output!=j->input)free(j->output);free(j->dict);free(j->input);free(j);}}
// Keep a zlib stream per busy worker. Resetting for the next chunk
// preserves independent raw DEFLATE streams and avoids allocator churn.
typedef struct {z_stream z;bool ready;} Codec;
static void release_codec(Codec*c){if(c->ready){deflateEnd(&c->z);c->ready=false;}}
static void compress_job(Job*j,int level,Codec*c){
    j->crc=(uint32_t)crc32(0,j->input,j->len);
    if(j->e->method==0){release_codec(c);j->output=j->input;j->olen=j->len;return;}
    if(!c->ready){memset(&c->z,0,sizeof(c->z));
        if(deflateInit2(&c->z,level,Z_DEFLATED,-15,8,Z_DEFAULT_STRATEGY)!=Z_OK){j->failed=1;return;}
        c->ready=true;
    }else if(deflateReset(&c->z)!=Z_OK){j->failed=1;release_codec(c);return;}
    z_stream*z=&c->z;
    if(j->dlen&&deflateSetDictionary(z,j->dict,j->dlen)!=Z_OK){j->failed=1;release_codec(c);return;}
    unsigned cap=(unsigned)deflateBound(z,j->len)+64;
    j->output=malloc(cap);if(!j->output){j->failed=1;release_codec(c);return;}
    z->next_in=j->input;z->avail_in=j->len;z->next_out=j->output;z->avail_out=cap;
    int r=deflate(z,j->last?Z_FINISH:Z_SYNC_FLUSH);
    if((j->last?r!=Z_STREAM_END:r!=Z_OK)||z->avail_in||!z->avail_out){j->failed=1;release_codec(c);return;}
    j->olen=(unsigned)z->total_out;
}
// Estimate useful parallel work, not the number of files. A chunk of
// incompressible DEFLATE costs much more CPU than copying a STORE chunk.
// The cap is common to the archive, including independent files and chunks.
static unsigned min_u(unsigned a,unsigned b){return a<b?a:b;}
static void adapt_locked(Pool*p){
    unsigned ready=p->count+p->running;
    unsigned demand=(unsigned)((p->work+256*1024-1)/(256*1024));
    p->target=min_u(p->cpu_cap,min_u(ready,demand));
    if(ready&&!p->target)p->target=1;
}
static void *worker(void*arg){
    Pool*p=arg;Codec codec={0};for(;;){pthread_mutex_lock(&p->lock);
        while(!p->stop&&(!p->count||p->running>=p->target)){
            release_codec(&codec);pthread_cond_wait(&p->wake,&p->lock);
        }
        if(!p->count&&p->stop){pthread_mutex_unlock(&p->lock);release_codec(&codec);return NULL;}
        Job*j=p->pending[p->head];p->head=(p->head+1)%MAXQUEUE;p->count--;int stop=p->stop;
        if(!stop){p->running++;if(p->running>p->peak_running)p->peak_running=p->running;}
        pthread_mutex_unlock(&p->lock);
        if(!stop)compress_job(j,p->level,&codec);else j->failed=1;
        pthread_mutex_lock(&p->lock);
        if(!stop)p->running--;
        p->work-=j->cost;j->done=1;adapt_locked(p);
        pthread_cond_broadcast(&p->done);pthread_cond_broadcast(&p->wake);
        pthread_mutex_unlock(&p->lock);
    }
}
static void submit(Pool*p,Job*j){
    pthread_mutex_lock(&p->lock);
    p->pending[(p->head+p->count++)%MAXQUEUE]=j;p->work+=j->cost;adapt_locked(p);
    // Create only workers justified by admitted CPU work. During reduction,
    // already-created workers park on the condition variable.
    while(p->n<p->target){if(pthread_create(&p->workers[p->n],NULL,worker,p))break;p->n++;}
    if(!p->n){ // If even one pthread is unavailable, keep the archive valid.
        p->head=(p->head+1)%MAXQUEUE;p->count--;p->work-=j->cost;adapt_locked(p);
        pthread_mutex_unlock(&p->lock);Codec c={0};compress_job(j,p->level,&c);release_codec(&c);j->done=1;return;
    }
    pthread_cond_broadcast(&p->wake);pthread_mutex_unlock(&p->lock);
}
static void init_pool(Pool*p,unsigned n,int level){
    memset(p,0,sizeof(*p));pthread_mutex_init(&p->lock,NULL);pthread_cond_init(&p->wake,NULL);pthread_cond_init(&p->done,NULL);
    p->level=level;p->cpu_cap=n;
}
static void set_cpu_cap(Pool*p,unsigned cap){
    if(cap==p->cpu_cap)return;pthread_mutex_lock(&p->lock);p->cpu_cap=cap;adapt_locked(p);
    pthread_cond_broadcast(&p->wake);pthread_mutex_unlock(&p->lock);
}
static void stop_pool(Pool*p){pthread_mutex_lock(&p->lock);p->stop=1;pthread_cond_broadcast(&p->wake);pthread_mutex_unlock(&p->lock);for(unsigned i=0;i<p->n;i++)pthread_join(p->workers[i],NULL);pthread_mutex_destroy(&p->lock);pthread_cond_destroy(&p->wake);pthread_cond_destroy(&p->done);}
static int timestamp(State*s,Entry*e){return u16(s,0x5455)||u16(s,5)||writeb(s,"\x01",1)||u32(s,e->mtime);}
static int header(State*s,Entry*e){
    e->offset=pos(s);e->wide=e->size>=0xffe00000ULL;
    uint16_t n=(uint16_t)strlen(e->name);
    return u32(s,0x04034b50)||u16(s,e->wide?45:20)||u16(s,0x0800)||u16(s,e->method)||u16(s,e->clock)||u16(s,e->date)||u32(s,0)
        ||u32(s,e->wide?U32MAX:0)||u32(s,e->wide?U32MAX:(uint32_t)e->size)||u16(s,n)||u16(s,9+(e->wide?20:0))
        ||writeb(s,e->name,n)||(e->wide&&(u16(s,1)||u16(s,16)||u64(s,e->size)||u64(s,0)))||timestamp(s,e);
}
static int patch(State*s,Entry*e){
    uint64_t end=pos(s);if(seekto(s,e->offset+14)||u32(s,e->crc))return -1;
    if(e->wide){if(seekto(s,e->offset+30+strlen(e->name)+12)||u64(s,e->csize))return -1;}
    else if(e->csize>=U32MAX||u32(s,(uint32_t)e->csize))return fail(s,"Unexpected ZIP64 size overflow");
    return seekto(s,end);
}
static int emit(State*s,Pool*p,Job*j){
    pthread_mutex_lock(&p->lock);while(!j->done)pthread_cond_wait(&p->done,&p->lock);pthread_mutex_unlock(&p->lock);
    if(ping(s,s->total))return -1;
    if(j->failed)return fail(s,"Compression failed");
    Entry*e=j->e;if(j->first&&header(s,e))return -1;
    if(writeb(s,j->output,j->olen))return -1;
    e->crc=(uint32_t)crc32_combine(e->crc,j->crc,j->len);e->csize+=j->olen;s->processed+=j->len;
    if(j->last&&patch(s,e))return -1;return ping(s,s->total);
}
static int read_exact(int fd,unsigned char*b,size_t n){while(n){ssize_t k=read(fd,b,n);if(k<0&&errno==EINTR)continue;if(k<=0)return -1;b+=k;n-=k;}return 0;}
// Use suffixes only as cost hints, never as the ZIP method decision.
static unsigned type_weight(const char*name){
    const char*ext=strrchr(name,'.');if(!ext)return 100;
    const char*codec[]={".jpg",".jpeg",".png",".heic",".webp",".avif",".mp4",".mov",".m4a",".mp3",".zip",".gz",".7z",".rar",".pdf",NULL};
    const char*text[]={".txt",".csv",".json",".xml",".log",".swift",".c",".h",".html",".md",NULL};
    for(int i=0;codec[i];i++)if(!strcasecmp(ext,codec[i]))return 150;
    for(int i=0;text[i];i++)if(!strcasecmp(ext,text[i]))return 75;
    return 100;
}
// Fast retains the same three-sample conservative STORE decision as 1.2.
// A large Balanced file gets a single sample only for cost estimation.
static bool sample_entry(int fd,Entry*e,bool fast){
    uint64_t size=e->size;e->weight=type_weight(e->name);
    if(size<256*1024 || (!fast&&size<8*MIB))return false;
    unsigned char in[65536],out[66000];
    uint64_t points[]={0,(size-sizeof(in))/2,size-sizeof(in)};
    unsigned sum=0,nread=0;bool store=fast;int samples=fast?3:1;
    for(int i=0;i<samples;i++){
        ssize_t got=pread(fd,in,sizeof(in),(off_t)points[i]);
        if(got!=(ssize_t)sizeof(in))return false;
        uLongf compressed=sizeof(out);
        if(compress2(out,&compressed,in,sizeof(in),1)!=Z_OK)return false;
        unsigned ratio=(unsigned)(compressed*100/sizeof(in));sum+=ratio;nread++;
        if(compressed*100<99*sizeof(in)){store=false;break;}
    }
    unsigned ratio=sum/nread;
    e->weight=ratio>=90?150:ratio<=10?40:ratio<=50?80:100;
    return store;
}
// Memory reserved by input, worst-case output, dictionary and zlib state.
// Limit is conservative transient queue budget, not process RSS.
static uint64_t reserve_bytes(unsigned len,uint16_t method){
    return sizeof(Job)+(len?len:1)+(method==8? (uint64_t)len+len/128+DICT+512*1024+256:0);
}
static uint64_t normal_budget(void){
    uint64_t ram=0;size_t len=sizeof(ram);
    if(sysctlbyname("hw.memsize",&ram,&len,NULL,0))ram=8ULL*1024*MIB;
    uint64_t budget=ram/128;if(budget<16*MIB)budget=16*MIB;
    if(budget>96*MIB)budget=96*MIB;return budget;
}
static unsigned pressure_cap(State*s,unsigned cap,uint64_t normal,uint64_t*budget,unsigned*phase){
    int pressure=s->pressure?s->pressure(s->ctx):0;*phase=pressure>=2?2:pressure==1?1:0;
    *budget=normal;if(pressure>=2){*budget=8*MIB;return 1;}
    if(pressure==1){*budget=normal/2;return cap>1?cap/2:1;}
    return cap;
}
static uint64_t work_cost(unsigned len,Entry*e,int fast){
    if(e->method==0)return 32768+(uint64_t)len/16;
    uint64_t work=(uint64_t)len*e->weight/100*(fast?1:2);
    return 65536+work;
}
static int drain_head(State*s,Pool*p,Job**q,unsigned*head,unsigned*nq,uint64_t*reserved){
    Job*j=q[*head];int rc=emit(s,p,j);*reserved-=j->reserved;free_job(j);
    *head=(*head+1)%MAXQUEUE;(*nq)--;return rc;
}
static int run_jobs(State*s,unsigned workers,int fast,bool automatic){
    Pool p;init_pool(&p,workers,fast?1:6);
    Job*q[MAXQUEUE];unsigned head=0,nq=0;int rc=0;uint64_t reserved=0,normal=normal_budget();Codec direct_codec={0};
    if(s->metrics)s->metrics->normal_budget_bytes=normal;
    for(size_t i=0;i<s->n&&!rc;i++){
        Entry*e=&s->entries[i];int fd=-1;bool regular=S_ISREG(e->mode);
        if(regular){fd=open(e->path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);struct stat st;
            if(fd<0||fstat(fd,&st)||!S_ISREG(st.st_mode)||(uint64_t)st.st_size!=e->size){if(fd>=0)close(fd);rc=fail(s,"File changed or cannot open: %s",e->path);break;}
            bool store=e->size&&sample_entry(fd,e,fast);
            e->method=e->size&&!store?8:0;
        }
        uint64_t left=e->size;unsigned char prev[DICT];unsigned plen=0;int first=1;
        do{
            if(ping(s,s->total)){rc=-1;break;}
            unsigned chunk=left>BLOCK?BLOCK:(unsigned)left;
            uint64_t estimate=reserve_bytes(chunk,e->method),budget;
            unsigned phase,cap=pressure_cap(s,workers,normal,&budget,&phase);set_cpu_cap(&p,cap);
            // One bounded, ordered commit queue preserves the DEFLATE stream.
            // If pressure reduces the budget, retire existing jobs before new admissions.
            unsigned queue_cap=2*cap;
            if(e->method==0&&queue_cap>8)queue_cap=8;
            while(nq&&(nq>=queue_cap||reserved+estimate>budget)){
                if((rc=drain_head(s,&p,q,&head,&nq,&reserved)))break;
            }
            if(rc)break;
            Job*j=calloc(1,sizeof(*j));if(!j){rc=fail(s,"Out of memory");break;}
            j->e=e;j->len=chunk;j->first=first;j->last=left==j->len;j->reserved=estimate;j->cost=work_cost(chunk,e,fast);
            j->input=malloc(j->len?j->len:1);if(!j->input){free_job(j);rc=fail(s,"Out of memory");break;}
            if(j->len){if(regular){if(read_exact(fd,j->input,j->len)){free_job(j);rc=fail(s,"File changed while reading: %s",e->path);break;}}
                else if(e->link)memcpy(j->input,e->link+(e->size-left),j->len);}
            if(e->method==8){j->dlen=plen;if(plen){j->dict=malloc(plen);if(!j->dict){free_job(j);rc=fail(s,"Out of memory");break;}memcpy(j->dict,prev,plen);}if(j->len>=DICT){plen=DICT;memcpy(prev,j->input+j->len-DICT,DICT);}else{unsigned keep=plen>DICT-j->len?DICT-j->len:plen;memmove(prev,prev+plen-keep,keep);memcpy(prev+keep,j->input,j->len);plen=keep+j->len;}}
            left-=j->len;first=0;
            // Direct tiny/STORE work only when there are no other admitted
            // jobs: avoid needless worker wakeups and don't oversubscribe.
            // Do not serialize a batch of many nontrivial independent entries
            // simply because each one is below the block-size threshold.
            bool micro=j->len<=1024, loneSmall=s->n<=4&&j->len<=16*1024;
            bool direct=!nq&&(micro||loneSmall)&&(e->method==0||automatic);
            q[(head+nq++)%MAXQUEUE]=j;reserved+=estimate;
            if(s->metrics){if(reserved>s->metrics->peak_reserved_bytes)s->metrics->peak_reserved_bytes=reserved;
                if(reserved>s->metrics->peak_reserved_at_pressure[phase])s->metrics->peak_reserved_at_pressure[phase]=reserved;s->metrics->admitted_at_pressure[phase]++;
                if(e->method==8)s->metrics->deflate_jobs++;else s->metrics->store_jobs++;if(direct)s->metrics->inline_jobs++;}
            if(direct){compress_job(j,p.level,&direct_codec);j->done=1;rc=drain_head(s,&p,q,&head,&nq,&reserved);}
            else{release_codec(&direct_codec);submit(&p,j);}
        }while(left&&!rc);
        if(fd>=0){struct stat after;unsigned char extra;
            if(!rc&&(fstat(fd,&after)||(uint64_t)after.st_size!=e->size||read(fd,&extra,1)!=0))rc=fail(s,"File changed while reading: %s",e->path);
            close(fd);}
    }
    while(nq&&!rc)rc=drain_head(s,&p,q,&head,&nq,&reserved);
    release_codec(&direct_codec);stop_pool(&p);
    if(s->metrics){s->metrics->peak_workers=p.peak_running;s->metrics->created_workers=p.n;}
    while(nq){free_job(q[head]);head=(head+1)%MAXQUEUE;nq--;}return rc;
}
static int central(State*s){
    uint64_t start=pos(s);
    for(size_t i=0;i<s->n;i++){if((i&255)==0&&ping(s,s->total))return -1;Entry*e=&s->entries[i];
        bool wide=e->wide||e->size>=U32MAX||e->csize>=U32MAX,off=e->offset>=U32MAX;
        uint16_t n=(uint16_t)strlen(e->name),extra=(wide?16:0)+(off?8:0);
        if(u32(s,0x02014b50)||u16(s,0x033f)||u16(s,(wide||off)?45:20)||u16(s,0x0800)||u16(s,e->method)||u16(s,e->clock)||u16(s,e->date)||u32(s,e->crc)
            ||u32(s,wide?U32MAX:(uint32_t)e->csize)||u32(s,wide?U32MAX:(uint32_t)e->size)||u16(s,n)||u16(s,9+(extra?extra+4:0))||u16(s,0)||u16(s,0)||u16(s,0)
            ||u32(s,(e->mode<<16)|(S_ISDIR(e->mode)?16:0))||u32(s,off?U32MAX:(uint32_t)e->offset)||writeb(s,e->name,n))return -1;
        if(extra&&(u16(s,1)||u16(s,extra)||(wide&&(u64(s,e->size)||u64(s,e->csize)))||(off&&u64(s,e->offset))))return -1;
        if(timestamp(s,e))return -1;
    }
    uint64_t len=pos(s)-start;bool zip64=s->n>=65535||start>=U32MAX||len>=U32MAX;
    if(zip64){uint64_t z=pos(s);if(u32(s,0x06064b50)||u64(s,44)||u16(s,0x032d)||u16(s,45)||u32(s,0)||u32(s,0)||u64(s,s->n)||u64(s,s->n)||u64(s,len)||u64(s,start)
        ||u32(s,0x07064b50)||u32(s,0)||u64(s,z)||u32(s,1))return -1;}
    return u32(s,0x06054b50)||u16(s,0)||u16(s,0)||u16(s,zip64?65535:(uint16_t)s->n)||u16(s,zip64?65535:(uint16_t)s->n)||u32(s,zip64?U32MAX:(uint32_t)len)||u32(s,zip64?U32MAX:(uint32_t)start)||u16(s,0);
}
int sq_archive_adaptive(const char*output,const char*const*paths,int count,int requested_workers,int fast,sq_progress progress,sq_memory_pressure pressure,void*context,sq_metrics*metrics,char*error,size_t error_cap){
    State s={.progress=progress,.pressure=pressure,.ctx=context,.metrics=metrics,.err=error,.errcap=error_cap};
    if(metrics)memset(metrics,0,sizeof(*metrics));
    if(error_cap)error[0]=0;
    if(count<=0)return fail(&s,"No input files");
    int rc=scan(&s,paths,count);bool created=false;
    if(!rc){int fd=open(output,O_WRONLY|O_CREAT|O_EXCL,0666);if(fd<0)rc=fail(&s,"Cannot create temporary archive: %s",strerror(errno));else{created=true;s.f=fdopen(fd,"wb");if(!s.f){close(fd);rc=fail(&s,"Cannot open temporary archive");}}}
    if(!rc){long cpus=sysconf(_SC_NPROCESSORS_ONLN);unsigned w=requested_workers>0?(unsigned)requested_workers:(unsigned)(cpus>0?cpus:4);
        if(requested_workers<=0&&w>8)w=8;
        if(cpus>0&&w>(unsigned)cpus)w=(unsigned)cpus;
        if(w>MAXWORKERS)w=MAXWORKERS;if(w<1)w=1;
        if(ping(&s,s.total)||run_jobs(&s,w,fast,requested_workers<=0)||central(&s))rc=-1;
    }
    if(s.f&&fclose(s.f)&&!rc)rc=fail(&s,"Cannot finish archive: %s",strerror(errno));
    if((rc||s.failed||s.cancelled)&&created)unlink(output);
    for(size_t i=0;i<s.n;i++){free(s.entries[i].path);free(s.entries[i].name);free(s.entries[i].link);}free(s.entries);
    return s.cancelled?1:(rc||s.failed?-1:0);
}

int sq_archive(const char*output,const char*const*paths,int count,int requested_workers,int fast,sq_progress progress,void*context,char*error,size_t error_cap){
    return sq_archive_adaptive(output,paths,count,requested_workers,fast,progress,NULL,context,NULL,error,error_cap);
}
