// The entries of `by_hash::BOUNDED_SCALAR_READS`: data only, read by the code there (which says what
// an entry means); not part of the translator's identity (`crate::sources`): each
// program's cache key takes what applies to it (`crate::emit::rules_for`).
&[
    // The mirror makeup's decoration blur, horizontal then vertical (1024x1024 viewport into
    // the 2048x2048 decoration atlas). `count = min(cb[0x08], 97)`, then for
    // i < count an `s_buffer_load_dwordx2` of an (offset, weight) pair at byte i*8 of the
    // raw SRV at table +0 (register offset: computed), sampling at +/-offset and accumulating
    // rgb*a*w and a*w. The title makes that view 16 bytes (two pairs) and sets the count to
    // 7; the console's range check returns zero for pairs 2-6. Served in-heap, pairs 2-6 read
    // the blur's own constants that follow the view (a weight of 29.0), and the decoration's
    // alpha saturates over the whole face (#3259).
    0xfd67_a8f1_ed9d_bd52,
    0x99c7_7b68_6a2d_332c,
]
