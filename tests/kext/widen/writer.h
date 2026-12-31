struct kf_write_op {
	void *dst;
	const void *src;
	size_t len;
};
/* writes len bytes (or nops spans in one rendezvous) of kernel text with every CPU parked; 0, EINVAL (bad args), or
   EIO: nothing written (CR0.WP would not clear), or the bytes read back differ, and the site(s) may hold part of
   the write */
int kf_write_texts(const struct kf_write_op *ops, size_t nops);
int kf_write_text(void *dst, const void *src, size_t len);
