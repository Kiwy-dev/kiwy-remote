#include "../host/KiwyPair.h"
int main(){
    tv::KiwyPair pair{"desktop","phone"},empty{"",""},same{"pc","pc"};
    if(!pair.accepts("desktop","phone")) return 1;
    if(pair.accepts("desktop","other") || pair.accepts("other","phone")) return 2;
    if(same.accepts("pc","pc") || empty.accepts("","")) return 3;
    return 0;
}
