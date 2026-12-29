/* Reference behavior for offline tests of the original fixtures. */
int
kf_check_patch(const struct kf_patch *p, const uint8_t *site, enum kf_state *st, const char **why)
{
	if (memcmp(site, p->expect, p->len) == 0) {
		*st = KF_NOT_APPLIED;
		return 0;
	}
	if (memcmp(site, p->replace, p->len) == 0 || (p->foreign != NULL && memcmp(site, p->foreign, p->len) == 0)) {
		*st = KF_FOREIGN;
		return 0;
	}
	*why = "neither the expected bytes nor the replacement at the site";
	return ESRCH;
}

int
kf_check_multipatch(const struct kf_multipatch *mp, const uint8_t *const *sites, enum kf_state *st, const char **why)
{
	if (mp == NULL || mp->sites == NULL || mp->nsites == 0 || sites == NULL) {
		*why = "multipatch has no sites";
		return ESRCH;
	}
	size_t n_expect = 0, n_replace = 0;
	for (size_t i = 0; i < mp->nsites; i++) {
		const struct kf_site *s = &mp->sites[i];
		if (s->expect == NULL || s->replace == NULL || sites[i] == NULL
		    || s->len == 0 || s->write_len == 0 || s->write_off > s->len
		    || s->write_len > s->len - s->write_off) {
			*why = "invalid multipatch site bounds";
			return ESRCH;
		}
		size_t tail_off = s->write_off + s->write_len;
		if (memcmp(s->expect, s->replace, s->write_off) != 0
		    || memcmp(s->expect + tail_off, s->replace + tail_off, s->len - tail_off) != 0) {
			*why = "multipatch replacement alters bytes outside write span";
			return ESRCH;
		}
		if (memcmp(sites[i], s->expect, s->len) == 0)
			n_expect++;
		else if (memcmp(sites[i], s->replace, s->len) == 0)
			n_replace++;
		else {
			*why = "neither the expected bytes nor the replacement at a site";
			return ESRCH;
		}
	}
	if (n_expect == mp->nsites) {
		*st = KF_NOT_APPLIED;
		return 0;
	}
	if (n_replace == mp->nsites) {
		*st = KF_FOREIGN;
		return 0;
	}
	*why = "only some sites of the fix hold the replacement";
	return ESRCH;
}

/* spec: docs/HOW-IT-WORKS.md "Reading and controlling it" -- two fixes whose writes share bytes, or a 64-byte line, could each
   have checked its own expected bytes and still break the other; the later is refused */
#define KF_LINE 64ULL

int
kf_claims_check(const struct kf_claims *c, const struct kf_span *s, size_t n, const char **with)
{
	for (size_t i = 0; i < n; i++) {
		if (s[i].len == 0 || s[i].addr > UINT64_MAX - s[i].len)
			return EINVAL;
		uint64_t lo = s[i].addr / KF_LINE, hi = (s[i].addr + s[i].len - 1) / KF_LINE;
		for (size_t j = 0; j < c->n; j++) {
			const struct kf_span *t = &c->v[j].span;
			uint64_t tlo = t->addr / KF_LINE, thi = (t->addr + t->len - 1) / KF_LINE;
			if (lo <= thi && tlo <= hi) {
				*with = c->v[j].fix;
				return EBUSY;
			}
		}
	}
	return 0;
}

int
kf_claims_add(struct kf_claims *c, const char *fix, const struct kf_span *s, size_t n)
{
	if (n > c->cap - c->n)
		return ENOSPC;
	for (size_t i = 0; i < n; i++)
		c->v[c->n++] = (struct kf_claim){ s[i], fix };
	return 0;
}
