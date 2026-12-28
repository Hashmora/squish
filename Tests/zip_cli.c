#include "../Squish/ZipEngine.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
typedef struct { uint64_t cancel,processed,pressure_after;int force_pressure,a,b; } Context;
static int progress(void *v,uint64_t p,uint64_t t){(void)t;Context*c=v;c->processed=p;return !c->cancel||p<c->cancel;}
static int pressure(void *v){Context*c=v;return c->force_pressure ? (c->processed>=c->pressure_after?c->b:c->a):0;}
int main(int argc,char**argv){
 if(argc<5)return 2;char err[1024];Context c={0};
 c.cancel=getenv("CANCEL_AFTER")?strtoull(getenv("CANCEL_AFTER"),0,10):0;
 if(getenv("PRESSURE")){c.force_pressure=1;c.a=c.b=atoi(getenv("PRESSURE"));}
 if(getenv("PRESSURE_AFTER")){c.force_pressure=1;c.pressure_after=strtoull(getenv("PRESSURE_AFTER"),0,10);c.a=0;c.b=2;}
 sq_metrics m={0};
 int r=sq_archive_adaptive(argv[3],(const char*const*)(argv+4),argc-4,atoi(argv[1]),atoi(argv[2]),progress,pressure,&c,&m,err,sizeof(err));
 if(getenv("METRICS"))fprintf(stderr,"{\"peak_workers\":%u,\"created_workers\":%u,\"peak_reserved_bytes\":%llu,\"normal_budget_bytes\":%llu,\"deflate_jobs\":%llu,\"store_jobs\":%llu,\"inline_jobs\":%llu,\"pressure_admissions\":[%llu,%llu,%llu],\"pressure_reserved\":[%llu,%llu,%llu]}\n",m.peak_workers,m.created_workers,(unsigned long long)m.peak_reserved_bytes,(unsigned long long)m.normal_budget_bytes,(unsigned long long)m.deflate_jobs,(unsigned long long)m.store_jobs,(unsigned long long)m.inline_jobs,(unsigned long long)m.admitted_at_pressure[0],(unsigned long long)m.admitted_at_pressure[1],(unsigned long long)m.admitted_at_pressure[2],(unsigned long long)m.peak_reserved_at_pressure[0],(unsigned long long)m.peak_reserved_at_pressure[1],(unsigned long long)m.peak_reserved_at_pressure[2]);
 if(r){fprintf(stderr,"%s\n",r==1?"cancelled":err);return r==1?3:1;}return 0;
}
