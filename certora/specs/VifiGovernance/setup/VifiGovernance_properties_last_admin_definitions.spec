// The mirror of the ADMIN_ROLE grants and its definitions, read by the last Admin's spec, which imports this file.

// SAFE: AccessManager's ADMIN_ROLE is the role id type(uint64).min
definition GV_ADMIN_ROLE_ID() returns uint64 = 0;

// SAFE: the mirror of the uint48 since field of each account's ADMIN_ROLE grant, zero where the account holds none.
ghost mapping(address => uint48) ghostGvAdminSince;

hook Sload uint48 since _roles[KEY uint64 role].members[KEY address account].since {
    if (role == GV_ADMIN_ROLE_ID()) {
        require(ghostGvAdminSince[account] == since, "SAFE: binds the read of an ADMIN_ROLE grant to its mirror");
    }
}

hook Sstore _roles[KEY uint64 role].members[KEY address account].since uint48 newSince {
    if (role == GV_ADMIN_ROLE_ID()) {
        ghostGvAdminSince[account] = newSince;
    }
}

// The selector of the function a rule calls, which the rule ties before its call.
ghost bytes4 ghostGvCalledSelector;

methods {
    // SAFE: the manager's check of its own call reads the called function's selector, as on real calldata
    // SCOPE: schedule and cancel read their carried call with it too and write no grant; execute and multicall stay out
    function AccessManager._checkSelector(bytes calldata) internal returns (bytes4) => ghostGvCalledSelector;
}

// Whether the account holds the only ADMIN_ROLE grant: its own since is set and every other account's is zero.
definition GV_THE_ONLY_ADMIN_GRANT(address admin) returns bool =
    ghostGvAdminSince[admin] != 0 && (forall address other. other != admin => ghostGvAdminSince[other] == 0);
