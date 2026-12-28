#include "../Squish/ZipEngine.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
static int progress(void *v,uint64_t p,uint64_t t){(void)t;uint64_t cancel=*(uint64_t*)v;return !cancel||p<cancel;}
int main(int argc,char**argv){
 if(argc<5)return 2;char err[1024];uint64_t c=getenv("CANCEL_AFTER")?strtoull(getenv("CANCEL_AFTER"),0,10):0;
 int r=sq_archive(argv[3],(const char*const*)(argv+4),argc-4,atoi(argv[1]),atoi(argv[2]),progress,&c,err,sizeof(err));
 if(r){fprintf(stderr,"%s\n",r==1?"cancelled":err);return r==1?3:1;}return 0;
}
