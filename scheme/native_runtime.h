#include <stdint.h>
typedef VileNativeValue V;
enum { UNINIT, INT, BOOL, LIST, FN, UNSPEC, ERR, REAL, VECTOR, READONLY_VECTOR, BYTEVECTOR, READONLY_BYTEVECTOR, STRING, READONLY_STRING, CHARACTER };
typedef VileNativePair Pair;
typedef struct Ctx {
#ifdef VILE_NATIVE_CAPTURE_WRITES
 V *caps;
#else
 const V *caps;
#endif
 Pair *next,*end;
#ifdef VILE_NATIVE_VECTORS
 const VileNativeHostApi *api; VileNativeVectorJournal *journal;
#endif
} Ctx;
static V val(int64_t x,int k){ return (V){x,k}; }
static V fail(void){return val(0,ERR);}
static int truth(V x){return x.k!=BOOL||x.x!=0;}
_Static_assert(sizeof(double)==sizeof(int64_t),"native real ABI");
static V real_value(double x){V out=val(0,REAL);__builtin_memcpy(&out.x,&x,sizeof x);return out;}
static double as_real(V x){
 if(x.k==INT)return (double)x.x;
 double out;__builtin_memcpy(&out,&x.x,sizeof out);return out;
}
// Compare with the actual binary value, without rounding the integer to f64.
static int integer_real_order(int64_t x,double y){
 if(y < -0x1p63)return 1;
 if(y >= 0x1p63)return -1;
 int64_t whole=(int64_t)y;
 if(x<whole)return -1;
 if(x>whole)return 1;
 double integral=(double)whole;
 return integral<y?-1:integral>y?1:0;
}
static int number_order(V x,V y){
 if(x.k==INT&&y.k==INT)return x.x<y.x?-1:x.x>y.x?1:0;
 if(x.k==INT){double b=as_real(y);return b!=b?2:integer_real_order(x.x,b);}
 if(y.k==INT){double a=as_real(x);return a!=a?2:-integer_real_order(y.x,a);}
 double a=as_real(x),b=as_real(y);
 if(a!=a||b!=b)return 2;
 return a<b?-1:a>b?1:0;
}
#ifdef VILE_NATIVE_VECTORS
static V vector_prim(Ctx*c,int id,int n,V*a){
 V out=fail();
 int op=id==P_VECTOR_REF?0:id==P_VECTOR_LENGTH?1:id==P_VECTOR_SET?2:
        id==P_BYTEVECTOR_REF?3:id==P_BYTEVECTOR_LENGTH?4:id==P_BYTEVECTOR_SET?5:
        id==P_STRING_LENGTH?6:7;
 c->api->vector(c->api->context,c->journal,op,a,n,&out);
 return out;
}
#endif
static V prim(Ctx*c,int id,int n,V*a){
#ifdef VILE_NATIVE_VECTORS
 if(id==P_VECTOR_REF||id==P_VECTOR_LENGTH||id==P_VECTOR_SET
    ||id==P_BYTEVECTOR_REF||id==P_BYTEVECTOR_LENGTH||id==P_BYTEVECTOR_SET
    ||id==P_STRING_REF||id==P_STRING_LENGTH)return vector_prim(c,id,n,a);
#endif
 if(id==P_CHAR_TO_INTEGER)return n==1&&a[0].k==CHARACTER?val(a[0].x,INT):fail();
#ifdef P_NOT
 if(id==P_NOT)return n==1&&a[0].k!=UNINIT&&a[0].k!=ERR?val(!truth(a[0]),BOOL):fail();
#endif
 int64_t z;
 if(id==P_ADD||id==P_SUBTRACT||id==P_MULTIPLY){
  if(id==P_SUBTRACT&&n<1)return fail();
  for(int i=0;i<n;i++)if(a[i].k!=INT&&a[i].k!=REAL)return fail();
  V total=val(id==P_MULTIPLY?1:0,INT);
  int begin=0;
  if(id==P_SUBTRACT){
   total=a[0];begin=1;
   if(n==1){
    if(total.k==REAL)return real_value(-as_real(total));
    if(__builtin_sub_overflow(INT64_C(0),total.x,&z))return fail();
    return val(z,INT);
   }
  }
  for(int i=begin;i<n;i++){
   if(total.k==INT&&a[i].k==INT){
    if(id==P_ADD){if(__builtin_add_overflow(total.x,a[i].x,&z))return fail();}
    else if(id==P_SUBTRACT){if(__builtin_sub_overflow(total.x,a[i].x,&z))return fail();}
    else if(__builtin_mul_overflow(total.x,a[i].x,&z))return fail();
    total=val(z,INT);
   }else{
    double x=as_real(total),y=as_real(a[i]);
    total=real_value(id==P_ADD?x+y:id==P_SUBTRACT?x-y:x*y);
   }
  }
  return total;
 }
 if(id==P_NUM_EQ||id==P_LESS||id==P_GREATER||id==P_LESS_EQUAL||id==P_GREATER_EQUAL){
  if(n<2)return fail();
  // Validate all arguments even when an earlier comparison is false.
  for(int i=0;i<n;i++)if(a[i].k!=INT&&a[i].k!=REAL)return fail();
  for(int i=1;i<n;i++){
   int order=number_order(a[i-1],a[i]);
   if(order==2||(id==P_NUM_EQ&&order!=0)||(id==P_LESS&&order>=0)||(id==P_GREATER&&order<=0)
      ||(id==P_LESS_EQUAL&&order>0)||(id==P_GREATER_EQUAL&&order<0))return val(0,BOOL);
  }
  return val(1,BOOL);
 }
 if(id==P_INEXACT_TO_EXACT){
  if(n!=1||(a[0].k!=INT&&a[0].k!=REAL))return fail();
  if(a[0].k==INT)return a[0];
  double x=as_real(a[0]);
  // Bounds reject nonfinite values before the potentially undefined C cast.
  if(!(x>=-0x1p63&&x<0x1p63))return fail();
  z=(int64_t)x;
  if((double)z!=x)return fail();
  return val(z,INT);
 }
 if(id==P_QUOTIENT||id==P_REMAINDER||id==P_MODULO){
  if(n!=2||a[0].k!=INT||a[1].k!=INT||a[1].x==0)return fail();
  int64_t x=a[0].x,y=a[1].x;
  // C division overflows for this pair, but its remainder is representable.
  if(x==INT64_MIN&&y==-1)return id==P_QUOTIENT?fail():val(0,INT);
  if(id==P_QUOTIENT)return val(x/y,INT);
  z=x%y;
  if(id==P_MODULO&&z!=0&&((z<0)!=(y<0)))z+=y;
  return val(z,INT);
 }
 if(id==P_CONS){
  if(n!=2||a[0].k!=INT||a[1].k!=LIST)return fail();
  if(c->next==c->end)return fail();
  Pair*p=c->next++;p->car=a[0].x;p->cdr=(Pair*)(intptr_t)a[1].x;return val((intptr_t)p,LIST);
 }
 if(id==P_CAR||id==P_CDR){
  if(n!=1||a[0].k!=LIST||!a[0].x)return fail();Pair*p=(Pair*)(intptr_t)a[0].x;
  return id==P_CAR?val(p->car,INT):val((intptr_t)p->cdr,LIST);
 }
 if(id==P_NULLP)return n==1?val(a[0].k==LIST&&!a[0].x,BOOL):fail();
 if(id==P_PAIRP)return n==1?val(a[0].k==LIST&&a[0].x,BOOL):fail();
 return fail();
}

// This copy deliberately retains integer-only result tags for optimizer proofs.
static V integer_prim(Ctx*c,int id,int n,V*a){
#ifdef VILE_NATIVE_VECTORS
 if(id==P_VECTOR_REF||id==P_VECTOR_LENGTH||id==P_VECTOR_SET
    ||id==P_BYTEVECTOR_REF||id==P_BYTEVECTOR_LENGTH||id==P_BYTEVECTOR_SET
    ||id==P_STRING_REF||id==P_STRING_LENGTH)return vector_prim(c,id,n,a);
#endif
 if(id==P_CHAR_TO_INTEGER)return n==1&&a[0].k==CHARACTER?val(a[0].x,INT):fail();
#ifdef P_NOT
 if(id==P_NOT)return n==1&&a[0].k!=UNINIT&&a[0].k!=ERR?val(!truth(a[0]),BOOL):fail();
#endif
 if(id==P_INEXACT_TO_EXACT)return n==1&&a[0].k==INT?a[0]:fail();
 int64_t z;
 if(id==P_ADD||id==P_SUBTRACT||id==P_MULTIPLY){
  if(id==P_SUBTRACT&&n<1)return fail();
  for(int i=0;i<n;i++)if(a[i].k!=INT)return fail();
  int begin=0;
  if(id==P_SUBTRACT){
   z=a[0].x;begin=1;
   if(n==1){if(__builtin_sub_overflow(INT64_C(0),z,&z))return fail();return val(z,INT);}
  }else z=id==P_ADD?0:1;
  for(int i=begin;i<n;i++){
   if(id==P_ADD){if(__builtin_add_overflow(z,a[i].x,&z))return fail();}
   else if(id==P_SUBTRACT){if(__builtin_sub_overflow(z,a[i].x,&z))return fail();}
   else if(__builtin_mul_overflow(z,a[i].x,&z))return fail();
  }
  return val(z,INT);
 }
 if(id==P_NUM_EQ||id==P_LESS||id==P_GREATER||id==P_LESS_EQUAL||id==P_GREATER_EQUAL){
  if(n<2)return fail();
  // Validate all arguments even when an earlier comparison is false.
  for(int i=0;i<n;i++)if(a[i].k!=INT)return fail();
  for(int i=1;i<n;i++){
   int64_t x=a[i-1].x,y=a[i].x;
   if((id==P_NUM_EQ&&x!=y)||(id==P_LESS&&x>=y)||(id==P_GREATER&&x<=y)
      ||(id==P_LESS_EQUAL&&x>y)||(id==P_GREATER_EQUAL&&x<y))return val(0,BOOL);
  }
  return val(1,BOOL);
 }
 if(id==P_QUOTIENT||id==P_REMAINDER||id==P_MODULO){
  if(n!=2||a[0].k!=INT||a[1].k!=INT||a[1].x==0)return fail();
  int64_t x=a[0].x,y=a[1].x;
  // C division overflows for this pair, but its remainder is representable.
  if(x==INT64_MIN&&y==-1)return id==P_QUOTIENT?fail():val(0,INT);
  if(id==P_QUOTIENT)return val(x/y,INT);
  z=x%y;
  if(id==P_MODULO&&z!=0&&((z<0)!=(y<0)))z+=y;
  return val(z,INT);
 }
 if(id==P_CONS){
  if(n!=2||a[0].k!=INT||a[1].k!=LIST)return fail();
  if(c->next==c->end)return fail();
  Pair*p=c->next++;p->car=a[0].x;p->cdr=(Pair*)(intptr_t)a[1].x;return val((intptr_t)p,LIST);
 }
 if(id==P_CAR||id==P_CDR){
  if(n!=1||a[0].k!=LIST||!a[0].x)return fail();Pair*p=(Pair*)(intptr_t)a[0].x;
  return id==P_CAR?val(p->car,INT):val((intptr_t)p->cdr,LIST);
 }
 if(id==P_NULLP)return n==1?val(a[0].k==LIST&&!a[0].x,BOOL):fail();
 if(id==P_PAIRP)return n==1?val(a[0].k==LIST&&a[0].x,BOOL):fail();
 return fail();
}
