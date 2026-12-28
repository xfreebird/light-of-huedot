#ifndef LIGHTOFHUEDOT_ACCELERATE_H
#define LIGHTOFHUEDOT_ACCELERATE_H

// The sums the shared sound analysis (ios/LightOfDot/Sound/SoundAnalyzer.swift) asks Apple's Accelerate for,
// with the names and the arguments they have there. Linux has no Accelerate; this stands in for it, so the
// Swift file is the same in both apps. Each does what Apple's documentation says the function of that name does.

typedef unsigned long vDSP_Length;
typedef long vDSP_Stride;

/// Single precision to double precision: C[n] = A[n].
void vDSP_vspdp(const float *A, vDSP_Stride IA, double *C, vDSP_Stride IC, vDSP_Length N);

/// The mean of A.
void vDSP_meanvD(const double *A, vDSP_Stride IA, double *C, vDSP_Length N);

/// Adds one number to every element: C[n] = A[n] + B.
void vDSP_vsaddD(const double *A, vDSP_Stride IA, const double *B, double *C, vDSP_Stride IC, vDSP_Length N);

/// The sum of the squares of A.
void vDSP_svesqD(const double *A, vDSP_Stride IA, double *C, vDSP_Length N);

/// Filters and takes every DF-th: C[n] = sum over p < P of A[n * DF + p] * F[p].
void vDSP_desampD(const double *A, vDSP_Stride DF, const double *F, double *C, vDSP_Length N, vDSP_Length P);

/// The dot product of A and B.
void vDSP_dotprD(const double *A, vDSP_Stride IA, const double *B, vDSP_Stride IB, double *C, vDSP_Length N);

#endif
