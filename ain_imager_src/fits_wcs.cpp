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

#include "fits_wcs.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <time.h>
#include <map>

namespace {

const double PI = 3.14159265358979323846;
const double DEG = PI / 180.0;
const size_t CARD_SIZE = 80;
const size_t BLOCK_SIZE = 2880;
const size_t MAX_HEADER_SIZE = BLOCK_SIZE * 200;  /* 7200 cards */

typedef std::map<std::string, std::string> cards_t;

std::string trim_right(std::string text) {
	const size_t last = text.find_last_not_of(' ');
	text.erase(last == std::string::npos ? 0 : last + 1);
	return text;
}

std::string upper(std::string text) {
	for (char &c : text) {
		c = (char)toupper((unsigned char)c);
	}
	return text;
}

bool is_end_card(const char *card) {
	return strncmp(card, "END     ", 8) == 0;
}

/* The value cards up to END, the values of strings without their quotes and
   the comments left out. False if there is no END. */
bool parse_cards(const char *header, size_t size, cards_t &cards) {
	for (size_t offset = 0; offset + CARD_SIZE <= size; offset += CARD_SIZE) {
		const char *card = header + offset;
		if (is_end_card(card)) {
			return true;
		}
		if (card[8] != '=' || card[9] != ' ') {
			continue;  /* COMMENT, HISTORY and the like */
		}
		const std::string keyword = trim_right(std::string(card, 8));
		const std::string value(card + 10, CARD_SIZE - 10);
		const size_t start = value.find_first_not_of(' ');
		if (start == std::string::npos) {
			continue;
		}
		std::string text;
		if (value[start] == '\'') {
			/* '' is a quote within the string */
			for (size_t i = start + 1; i < value.size(); i++) {
				if (value[i] == '\'') {
					if (i + 1 < value.size() && value[i + 1] == '\'') {
						text += '\'';
						i++;
						continue;
					}
					break;
				}
				text += value[i];
			}
		} else {
			const size_t slash = value.find('/', start);
			text = value.substr(start, slash == std::string::npos ? std::string::npos : slash - start);
		}
		cards[keyword] = trim_right(text);
	}
	return false;
}

bool number(const cards_t &cards, const char *keyword, double &value) {
	const auto found = cards.find(keyword);
	if (found == cards.end()) {
		return false;
	}
	/* Fortran style exponents, 1.5D-04 */
	std::string text = found->second;
	for (char &c : text) {
		if (c == 'D' || c == 'd') {
			c = 'E';
		}
	}
	char *end = nullptr;
	const double parsed = strtod(text.c_str(), &end);
	if (end == text.c_str() || !isfinite(parsed)) {
		return false;
	}
	value = parsed;
	return true;
}

std::string text(const cards_t &cards, const char *keyword) {
	const auto found = cards.find(keyword);
	return found == cards.end() ? std::string() : found->second;
}

/* The linear part of a TAN world coordinate system, degrees. */
struct wcs_t {
	double crval1, crval2;
	double crpix1, crpix2;
	double cd[2][2];
};

/* FITS pixel coordinates, the first pixel being 1, to the sky in degrees. */
void pixel_to_sky(const wcs_t &wcs, double p1, double p2, double &ra, double &dec) {
	const double dx = p1 - wcs.crpix1, dy = p2 - wcs.crpix2;
	const double xi = (wcs.cd[0][0] * dx + wcs.cd[0][1] * dy) * DEG;
	const double eta = (wcs.cd[1][0] * dx + wcs.cd[1][1] * dy) * DEG;
	const double dec0 = wcs.crval2 * DEG;
	const double denominator = cos(dec0) - eta * sin(dec0);
	ra = fmod(wcs.crval1 + atan2(xi, denominator) / DEG + 720, 360);
	dec = atan2(sin(dec0) + eta * cos(dec0), hypot(xi, denominator)) / DEG;
}

/* The sky to the plane touching it at ra0, dec0 - xi to the east and eta to
   the north, degrees. */
bool sky_to_tangent(double ra0, double dec0, double ra, double dec, double &xi, double &eta) {
	const double d_ra = (ra - ra0) * DEG;
	const double sin_dec = sin(dec * DEG), cos_dec = cos(dec * DEG);
	const double sin_dec0 = sin(dec0 * DEG), cos_dec0 = cos(dec0 * DEG);
	const double cos_c = sin_dec0 * sin_dec + cos_dec0 * cos_dec * cos(d_ra);
	if (cos_c <= 0) {
		return false;
	}
	xi = cos_dec * sin(d_ra) / cos_c / DEG;
	eta = (cos_dec0 * sin_dec - sin_dec0 * cos_dec * cos(d_ra)) / cos_c / DEG;
	return true;
}

}

bool fits_wcs_frame_from_header(const char *header, size_t size, fits_wcs_frame *frame, std::string *error) {
	auto fail = [&](const char *reason) {
		if (error) {
			*error = reason;
		}
		return false;
	};
	if (size < CARD_SIZE || strncmp(header, "SIMPLE  =", 9) != 0) {
		return fail("It is not a FITS file.");
	}
	cards_t cards;
	if (!parse_cards(header, size, cards)) {
		return fail("Its FITS header has no end.");
	}
	double naxis1 = 0, naxis2 = 0;
	if (!number(cards, "NAXIS1", naxis1) || !number(cards, "NAXIS2", naxis2) || naxis1 < 1 || naxis2 < 1) {
		return fail("It has no image in its primary header.");
	}
	const std::string ctype1 = upper(text(cards, "CTYPE1")), ctype2 = upper(text(cards, "CTYPE2"));
	if (ctype1.compare(0, 4, "RA--") != 0 || ctype2.compare(0, 4, "DEC-") != 0) {
		return fail("Its header has no plate solution.");
	}
	/* TAN, TAN-SIP and TPV - the distortions are left out, they are small at
	   the center */
	if ((ctype1.find("-TAN") == std::string::npos && ctype1.find("-TPV") == std::string::npos) ||
	    (ctype2.find("-TAN") == std::string::npos && ctype2.find("-TPV") == std::string::npos)) {
		return fail("Its plate solution is not in the gnomonic (TAN) projection.");
	}
	wcs_t wcs;
	if (!number(cards, "CRVAL1", wcs.crval1) || !number(cards, "CRVAL2", wcs.crval2) ||
	    !number(cards, "CRPIX1", wcs.crpix1) || !number(cards, "CRPIX2", wcs.crpix2)) {
		return fail("Its plate solution is incomplete.");
	}
	double value;
	const bool has_cd =
		cards.count("CD1_1") || cards.count("CD1_2") || cards.count("CD2_1") || cards.count("CD2_2");
	if (has_cd) {
		/* the elements left out are zero */
		const char *keywords[2][2] = { { "CD1_1", "CD1_2" }, { "CD2_1", "CD2_2" } };
		for (int i = 0; i < 2; i++) {
			for (int j = 0; j < 2; j++) {
				wcs.cd[i][j] = number(cards, keywords[i][j], value) ? value : 0;
			}
		}
	} else {
		double cdelt1, cdelt2;
		if (!number(cards, "CDELT1", cdelt1) || !number(cards, "CDELT2", cdelt2)) {
			return fail("Its plate solution has no scale.");
		}
		const bool has_pc =
			cards.count("PC1_1") || cards.count("PC1_2") || cards.count("PC2_1") || cards.count("PC2_2");
		if (has_pc) {
			/* the matrix left out is the identity */
			const char *keywords[2][2] = { { "PC1_1", "PC1_2" }, { "PC2_1", "PC2_2" } };
			const double cdelt[2] = { cdelt1, cdelt2 };
			for (int i = 0; i < 2; i++) {
				for (int j = 0; j < 2; j++) {
					wcs.cd[i][j] = cdelt[i] * (number(cards, keywords[i][j], value) ? value : (i == j ? 1 : 0));
				}
			}
		} else {
			const double rotation = (number(cards, "CROTA2", value) ? value : 0) * DEG;
			wcs.cd[0][0] = cdelt1 * cos(rotation);
			wcs.cd[0][1] = -cdelt2 * sin(rotation);
			wcs.cd[1][0] = cdelt1 * sin(rotation);
			wcs.cd[1][1] = cdelt2 * cos(rotation);
		}
	}
	if (fabs(wcs.cd[0][0] * wcs.cd[1][1] - wcs.cd[0][1] * wcs.cd[1][0]) < 1e-20) {
		return fail("Its plate solution is degenerate.");
	}

	/* The center of the image, and the matrix there - the rotation of the
	   solvers is measured against north at the center, which is not at the
	   reference pixel of every solution. */
	const double c1 = (naxis1 + 1) / 2, c2 = (naxis2 + 1) / 2;
	double ra, dec;
	pixel_to_sky(wcs, c1, c2, ra, dec);
	double cd[2][2];
	for (int axis = 0; axis < 2; axis++) {
		double xi[2], eta[2];
		for (int side = 0; side < 2; side++) {
			const double step = side ? -1 : 1;
			double point_ra, point_dec;
			pixel_to_sky(wcs, c1 + (axis == 0 ? step : 0), c2 + (axis == 1 ? step : 0), point_ra, point_dec);
			if (!sky_to_tangent(ra, dec, point_ra, point_dec, xi[side], eta[side])) {
				return fail("Its plate solution is degenerate.");
			}
		}
		cd[0][axis] = (xi[0] - xi[1]) / 2;
		cd[1][axis] = (eta[0] - eta[1]) / 2;
	}

	/* Rotation and parity the way astrometry.net derives them from the CD
	   matrix (tan_get_orientation() in its sip-utils.c), as the INDIGO solvers
	   report them. */
	const double det = cd[0][0] * cd[1][1] - cd[0][1] * cd[1][0];
	const double sign = det >= 0 ? 1 : -1;
	const double angle = -atan2(sign * cd[1][0] - cd[0][1], sign * cd[0][0] + cd[1][1]) / DEG;
	const double scale = sqrt(fabs(det));

	frame->ra = ra / 15;
	frame->dec = dec;
	frame->width = naxis1 * scale;
	frame->height = naxis2 * scale;
	frame->angle = fmod(angle + 720, 360);
	frame->parity = det < 0 ? 1 : -1;
	frame->equinox = 2000;
	if (number(cards, "EQUINOX", value) || number(cards, "EPOCH", value)) {
		frame->equinox = value;
	}
	if (upper(text(cards, "RADESYS")) == "ICRS") {
		frame->equinox = 2000;
	}
	return true;
}

bool fits_wcs_read_frame(const char *path, fits_wcs_frame *frame, std::string *error) {
	FILE *file = fopen(path, "rb");
	if (file == nullptr) {
		if (error) {
			*error = "It can not be opened.";
		}
		return false;
	}
	std::string header;
	char block[BLOCK_SIZE];
	bool ended = false;
	while (!ended && header.size() < MAX_HEADER_SIZE && fread(block, BLOCK_SIZE, 1, file) == 1) {
		header.append(block, BLOCK_SIZE);
		for (size_t offset = 0; offset < BLOCK_SIZE; offset += CARD_SIZE) {
			if (is_end_card(block + offset)) {
				ended = true;
				break;
			}
		}
	}
	fclose(file);
	return fits_wcs_frame_from_header(header.data(), header.size(), frame, error);
}

void fits_wcs_precess(double from_equinox, double to_equinox, double *ra, double *dec) {
	/* the equinox of now, as indigo_jnow() */
	const double now = 2000.0 + ((double)time(nullptr) / 86400.0 + 2440587.5 - 2451545.0) / 365.25;
	const double eq0 = from_equinox == 0 ? now : from_equinox;
	const double eq1 = to_equinox == 0 ? now : to_equinox;
	if (eq0 == eq1) {
		return;
	}
	const double a0 = *ra * 15 * DEG, d0 = *dec * DEG;
	const double x0 = cos(d0) * cos(a0), y0 = cos(d0) * sin(a0), z0 = sin(d0);
	const double st = (eq0 - 2000.0) * 0.001;
	const double t = (eq1 - eq0) * 0.001;
	const double sec = DEG / 3600.0;
	const double a = sec * t * (23062.181 + st * (139.656 + 0.0139 * st) + t * (30.188 - 0.344 * st + 17.998 * t));
	const double b = sec * t * t * (79.280 + 0.410 * st + 0.205 * t) + a;
	const double c = sec * t * (20043.109 - st * (85.33 + 0.217 * st) + t * (-42.665 - 0.217 * st - 41.833 * t));
	const double sin_a = sin(a), sin_b = sin(b), sin_c = sin(c);
	const double cos_a = cos(a), cos_b = cos(b), cos_c = cos(c);
	const double x1 = (cos_a * cos_b * cos_c - sin_a * sin_b) * x0 + (-sin_a * cos_b * cos_c - cos_a * sin_b) * y0 + (-sin_c * cos_b) * z0;
	const double y1 = (cos_a * cos_c * sin_b + sin_a * cos_b) * x0 + (-sin_a * cos_c * sin_b + cos_a * cos_b) * y0 + (-sin_b * sin_c) * z0;
	const double z1 = (cos_a * sin_c) * x0 + (-sin_a * sin_c) * y0 + cos_c * z0;
	double a1 = atan2(y1, x1);
	if (a1 < 0) {
		a1 += 2 * PI;
	}
	*ra = a1 / DEG / 15;
	*dec = asin(z1 > 1 ? 1 : z1 < -1 ? -1 : z1) / DEG;
}

bool fits_wcs_is_fits_name(const char *path) {
	const char *dot = strrchr(path, '.');
	if (dot == nullptr) {
		return false;
	}
	const std::string extension = upper(std::string(dot + 1));
	return extension == "FIT" || extension == "FITS" || extension == "FTS";
}
