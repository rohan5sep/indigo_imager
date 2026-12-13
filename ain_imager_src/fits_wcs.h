// Copyright (c) 2026 Rumen G.Bogdanovski
// All rights reserved.
//
// You can use this software under the terms of 'INDIGO Astronomy
// open-source license' (see LICENSE.md).
//
// THIS SOFTWARE IS PROVIDED BY THE AUTHORS 'AS IS' AND ANY EXPRESS
// OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
// ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
// DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE
// GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
// WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
// NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#ifndef _FITS_WCS_H
#define _FITS_WCS_H

#include <stddef.h>
#include <string>

/* The frame of a plate solved FITS image, from the world coordinate system
   other software wrote to its header (CRVAL, CRPIX and the CD matrix, or
   CDELT with PC or CROTA2, in the TAN projection) - the same values the INDIGO
   plate solvers report for the image, so a file solved before needs no solve. */
typedef struct {
	double ra;       /* the center of the image, hours, in the equinox of the header */
	double dec;      /* degrees */
	double width;    /* degrees */
	double height;   /* degrees */
	double angle;    /* degrees, 0 to 360, the convention of astrometry.net and the INDIGO solvers */
	int parity;      /* 1 or -1, as the INDIGO solvers report it */
	double equinox;  /* 2000 unless the header says otherwise */
} fits_wcs_frame;

/* The frame from a FITS header - the 2880 byte blocks of 80 character cards up
   to END. False with the reason if the header has no usable WCS. */
bool fits_wcs_frame_from_header(const char *header, size_t size, fits_wcs_frame *frame, std::string *error);

/* The same, reading the primary header of a file. */
bool fits_wcs_read_frame(const char *path, fits_wcs_frame *frame, std::string *error);

/* A file name that looks like a FITS file. */
bool fits_wcs_is_fits_name(const char *path);

/* Precess ra (hours) and dec (degrees) from one equinox to another, 0 being
   the equinox of now - the precession of indigo_precess(), which the INDIGO
   client library leaves out. */
void fits_wcs_precess(double from_equinox, double to_equinox, double *ra, double *dec);

#endif /* _FITS_WCS_H */
