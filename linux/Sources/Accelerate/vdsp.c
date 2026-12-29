#include "Accelerate.h"

void vDSP_vspdp(const float *A, vDSP_Stride IA, double *C, vDSP_Stride IC, vDSP_Length N) {
    for (vDSP_Length n = 0; n < N; n++) C[n * IC] = (double)A[n * IA];
}

void vDSP_meanvD(const double *A, vDSP_Stride IA, double *C, vDSP_Length N) {
    double sum = 0;
    for (vDSP_Length n = 0; n < N; n++) sum += A[n * IA];
    *C = N > 0 ? sum / (double)N : 0;
}

void vDSP_vsaddD(const double *A, vDSP_Stride IA, const double *B, double *C, vDSP_Stride IC, vDSP_Length N) {
    const double add = *B;
    for (vDSP_Length n = 0; n < N; n++) C[n * IC] = A[n * IA] + add;
}

void vDSP_svesqD(const double *A, vDSP_Stride IA, double *C, vDSP_Length N) {
    double sum = 0;
    for (vDSP_Length n = 0; n < N; n++) sum += A[n * IA] * A[n * IA];
    *C = sum;
}

void vDSP_desampD(const double *A, vDSP_Stride DF, const double *F, double *C, vDSP_Length N, vDSP_Length P) {
    for (vDSP_Length n = 0; n < N; n++) {
        double sum = 0;
        for (vDSP_Length p = 0; p < P; p++) sum += A[n * DF + p] * F[p];
        C[n] = sum;
    }
}

void vDSP_dotprD(const double *A, vDSP_Stride IA, const double *B, vDSP_Stride IB, double *C, vDSP_Length N) {
    double sum = 0;
    for (vDSP_Length n = 0; n < N; n++) sum += A[n * IA] * B[n * IB];
    *C = sum;
}
