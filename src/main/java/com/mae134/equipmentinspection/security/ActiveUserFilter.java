package com.mae134.equipmentinspection.security;

import com.mae134.equipmentinspection.user.UserRepository;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import org.springframework.security.authentication.AuthenticationTrustResolver;
import org.springframework.security.authentication.AuthenticationTrustResolverImpl;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.web.DefaultRedirectStrategy;
import org.springframework.security.web.authentication.logout.SecurityContextLogoutHandler;
import org.springframework.security.web.servlet.util.matcher.PathPatternRequestMatcher;
import org.springframework.web.filter.OncePerRequestFilter;

final class ActiveUserFilter extends OncePerRequestFilter {

  private final UserRepository users;
  private final AuthenticationTrustResolver trustResolver = new AuthenticationTrustResolverImpl();
  private final SecurityContextLogoutHandler logout = new SecurityContextLogoutHandler();
  private final DefaultRedirectStrategy redirect = new DefaultRedirectStrategy();
  private final PathPatternRequestMatcher api = PathPatternRequestMatcher.pathPattern("/api/**");

  ActiveUserFilter(UserRepository users) {
    this.users = users;
  }

  @Override
  protected void doFilterInternal(
      HttpServletRequest request, HttpServletResponse response, FilterChain chain)
      throws ServletException, IOException {
    Authentication authentication = SecurityContextHolder.getContext().getAuthentication();
    if (!trustResolver.isAuthenticated(authentication)) {
      chain.doFilter(request, response);
      return;
    }

    boolean valid;
    try {
      valid =
          authentication.getPrincipal() instanceof IdentifiedUserDetails principal
              && users
                  .findById(principal.userId())
                  .filter(user -> Boolean.TRUE.equals(user.getActive()))
                  .filter(user -> user.getEmail().equals(authentication.getName()))
                  .isPresent();
    } catch (RuntimeException ex) {
      logout.logout(request, response, authentication);
      response.setStatus(HttpServletResponse.SC_SERVICE_UNAVAILABLE);
      return;
    }

    if (valid) {
      chain.doFilter(request, response);
      return;
    }

    logout.logout(request, response, authentication);
    if (api.matches(request)) {
      response.setStatus(HttpServletResponse.SC_UNAUTHORIZED);
    } else {
      redirect.sendRedirect(request, response, "/login");
    }
  }
}
