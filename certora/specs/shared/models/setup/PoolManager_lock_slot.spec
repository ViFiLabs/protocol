// no getter: the lock slot is an internal constant of v4's Lock library
definition PM_IS_UNLOCKED_SLOT() returns bytes32 =
    to_bytes32(0xc090fc4683624cfc3884e9d8de5eca132f2d0ec062aff75d43c0465d5ceeab23);
