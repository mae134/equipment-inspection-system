package com.mae134.equipmentinspection.security;

import java.io.Serial;
import org.springframework.security.core.authority.AuthorityUtils;
import org.springframework.security.core.userdetails.User;

final class IdentifiedUserDetails extends User {

  @Serial private static final long serialVersionUID = 1L;

  private final long userId;

  IdentifiedUserDetails(long userId, String email, String password, boolean active, String role) {
    super(
        email,
        password,
        active,
        true,
        true,
        true,
        AuthorityUtils.createAuthorityList("ROLE_" + role));
    this.userId = userId;
  }

  long userId() {
    return userId;
  }
}
