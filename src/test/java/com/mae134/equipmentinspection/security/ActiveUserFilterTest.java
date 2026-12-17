package com.mae134.equipmentinspection.security;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.doThrow;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestBuilders.formLogin;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.csrf;
import static org.springframework.security.test.web.servlet.response.SecurityMockMvcResultMatchers.authenticated;
import static org.springframework.security.test.web.servlet.response.SecurityMockMvcResultMatchers.unauthenticated;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.redirectedUrl;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import com.mae134.equipmentinspection.inspection.InspectionRepository;
import com.mae134.equipmentinspection.user.UserDeletionService;
import com.mae134.equipmentinspection.user.UserRegistrationService;
import com.mae134.equipmentinspection.user.UserRepository;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.dao.DataAccessResourceFailureException;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.mock.web.MockFilterChain;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.mock.web.MockHttpSession;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.AuthorityUtils;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.core.context.SecurityContextImpl;
import org.springframework.security.core.userdetails.User;
import org.springframework.security.web.context.HttpSessionSecurityContextRepository;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;
import org.springframework.test.web.servlet.MockMvc;

@SpringBootTest(
    properties = {
      "spring.datasource.url=jdbc:h2:mem:active-user-filter",
      "spring.sql.init.mode=never",
      "spring.jpa.show-sql=false"
    })
@AutoConfigureMockMvc
class ActiveUserFilterTest {
  private static final String PASSWORD = "synthetic-test-password";

  @Autowired private MockMvc mvc;
  @Autowired private UserRegistrationService registration;
  @Autowired private UserDeletionService deletion;
  @Autowired private InspectionRepository inspections;
  @Autowired private JdbcTemplate jdbc;
  @MockitoSpyBean private UserRepository users;

  @ParameterizedTest
  @ValueSource(booleans = {false, true})
  void deletionRejectsNewLoginAndInvalidatesExistingSession(boolean logical) throws Exception {
    String email = register("ADMIN");
    long id = users.findByEmail(email).orElseThrow().getId();
    MockHttpSession session = login(email);
    if (logical) {
      jdbc.update(
          """
          insert into inspection (equipment_id,user_id,inspection_at,created_at,updated_at)
          values (?,?,current_timestamp,current_timestamp,current_timestamp)
          """,
          equipment(),
          id);
    }
    assertThat(deletion.delete(deletion.inspect(email)))
        .isEqualTo(
            logical
                ? UserDeletionService.DeletionMode.LOGICAL
                : UserDeletionService.DeletionMode.PHYSICAL);

    mvc.perform(formLogin().user(email).password(PASSWORD))
        .andExpect(redirectedUrl("/login?error"))
        .andExpect(unauthenticated());
    mvc.perform(get("/equipment/new").session(session))
        .andExpect(redirectedUrl("/login"))
        .andExpect(r -> assertThat(r.getHandler()).isNull());
    assertThat(session.isInvalid()).isTrue();
  }

  @Test
  void reRegistrationCannotReviveSessionForPreviousId() throws Exception {
    String email = register("ADMIN");
    long oldId = users.findByEmail(email).orElseThrow().getId();
    MockHttpSession session = login(email);

    deletion.delete(deletion.inspect(email));
    registration.register("Replacement", email, PASSWORD.toCharArray(), "ADMIN");
    assertThat(users.findByEmail(email).orElseThrow().getId()).isNotEqualTo(oldId);
    mvc.perform(get("/api/inspections").session(session))
        .andExpect(status().isUnauthorized())
        .andExpect(r -> assertThat(r.getHandler()).isNull());
    assertThat(session.isInvalid()).isTrue();
    mvc.perform(get("/api/inspections").session(login(email))).andExpect(status().isOk());
  }

  @ParameterizedTest
  @ValueSource(booleans = {false, true})
  void rejectsLegacyPrincipalsAndEmailMismatch(boolean legacy) throws Exception {
    String email = register("ADMIN");
    MockHttpSession session;
    if (legacy) {
      session = new MockHttpSession();
      var auth =
          UsernamePasswordAuthenticationToken.authenticated(
              User.withUsername(email).password("").roles("ADMIN").build(),
              null,
              AuthorityUtils.createAuthorityList("ROLE_ADMIN"));
      session.setAttribute(
          HttpSessionSecurityContextRepository.SPRING_SECURITY_CONTEXT_KEY,
          new SecurityContextImpl(auth));
    } else {
      session = login(email);
      jdbc.update("update users set email = ? where email = ?", "changed-" + email, email);
    }
    mvc.perform(get("/api/inspections").session(session))
        .andExpect(status().isUnauthorized())
        .andExpect(r -> assertThat(r.getHandler()).isNull());
    assertThat(session.isInvalid()).isTrue();
  }

  @Test
  void invalidAuthenticationDoesNotCreateASession() throws Exception {
    var auth =
        UsernamePasswordAuthenticationToken.authenticated(
            "legacy@example.test", null, AuthorityUtils.createAuthorityList("ROLE_ADMIN"));
    var request = new MockHttpServletRequest("GET", "/api/inspections");
    var response = new MockHttpServletResponse();
    var chain = new MockFilterChain();
    SecurityContextHolder.setContext(new SecurityContextImpl(auth));
    try {
      new ActiveUserFilter(users).doFilter(request, response, chain);
      assertThat(response.getStatus()).isEqualTo(401);
      assertThat(request.getSession(false)).isNull();
      assertThat(SecurityContextHolder.getContext().getAuthentication()).isNull();
      assertThat(chain.getRequest()).isNull();
    } finally {
      SecurityContextHolder.clearContext();
    }
  }

  @Test
  void databaseFailureRejectsRequestWithoutLeakingDetails() throws Exception {
    String email = register("ADMIN");
    MockHttpSession session = login(email);
    long id = users.findByEmail(email).orElseThrow().getId();
    doThrow(new DataAccessResourceFailureException("synthetic-sensitive-detail"))
        .when(users)
        .findById(id);

    mvc.perform(get("/api/inspections").session(session))
        .andExpect(status().isServiceUnavailable())
        .andExpect(content().string(""))
        .andExpect(r -> assertThat(r.getHandler()).isNull());
    assertThat(session.isInvalid()).isTrue();
  }

  @Test
  void validSessionKeepsRoleEnforcementCsrfAndLogout() throws Exception {
    mvc.perform(get("/login")).andExpect(status().isOk());
    mvc.perform(get("/api/inspections")).andExpect(status().is3xxRedirection());
    var inspector = login(register("INSPECTOR"));
    mvc.perform(get("/dashboard").session(inspector)).andExpect(status().isOk());
    mvc.perform(get("/api/inspections").session(inspector)).andExpect(status().isForbidden());

    var admin = login(register("ADMIN"));
    mvc.perform(post("/api/inspections").session(admin)).andExpect(status().isForbidden());
    mvc.perform(get("/api/inspections").session(admin)).andExpect(status().isOk());
    assertThat(admin.isInvalid()).isFalse();
    mvc.perform(post("/logout").session(admin).with(csrf()))
        .andExpect(redirectedUrl("/login?logout"));
    assertThat(admin.isInvalid()).isTrue();
    mvc.perform(get("/api/inspections")).andExpect(status().is3xxRedirection());
  }

  @Test
  void apiRejectsUnavailableAssigneesAndKeepsUnchangedHistoricalAssignee() throws Exception {
    var admin = login(register("ADMIN"));
    long equipmentId = equipment();
    long assigned = users.findByEmail(register("INSPECTOR")).orElseThrow().getId();
    long inactive = users.findByEmail(register("INSPECTOR")).orElseThrow().getId();
    long replacement = users.findByEmail(register("INSPECTOR")).orElseThrow().getId();
    jdbc.update("update users set active = false where id = ?", inactive);
    long priorCount = inspections.count();

    mvc.perform(
            post("/api/inspections")
                .session(admin)
                .with(csrf())
                .contentType(MediaType.APPLICATION_JSON)
                .content(inspection(equipmentId, Long.MAX_VALUE)))
        .andExpect(status().isNotFound());
    mvc.perform(
            post("/api/inspections")
                .session(admin)
                .with(csrf())
                .contentType(MediaType.APPLICATION_JSON)
                .content(inspection(equipmentId, inactive)))
        .andExpect(status().isBadRequest());
    assertThat(inspections.count()).isEqualTo(priorCount);

    mvc.perform(
            post("/api/inspections")
                .session(admin)
                .with(csrf())
                .contentType(MediaType.APPLICATION_JSON)
                .content(inspection(equipmentId, assigned)))
        .andExpect(status().isOk());
    long id =
        jdbc.queryForObject(
            "select id from inspection where equipment_id = ?", Long.class, equipmentId);
    jdbc.update("update users set active = false where id = ?", assigned);
    mvc.perform(
            put("/api/inspections/{id}", id)
                .session(admin)
                .with(csrf())
                .contentType(MediaType.APPLICATION_JSON)
                .content(inspection(equipmentId, assigned)))
        .andExpect(status().isOk());
    mvc.perform(
            put("/api/inspections/{id}", id)
                .session(admin)
                .with(csrf())
                .contentType(MediaType.APPLICATION_JSON)
                .content(inspection(equipmentId, inactive)))
        .andExpect(status().isBadRequest());
    assertThat(inspections.findById(id).orElseThrow().getUser().getId()).isEqualTo(assigned);
    mvc.perform(
            put("/api/inspections/{id}", id)
                .session(admin)
                .with(csrf())
                .contentType(MediaType.APPLICATION_JSON)
                .content(inspection(equipmentId, replacement)))
        .andExpect(status().isOk());
    assertThat(inspections.findById(id).orElseThrow().getUser().getId()).isEqualTo(replacement);
    assertThat(inspections.count()).isEqualTo(priorCount + 1);
  }

  private String register(String role) {
    String email = UUID.randomUUID() + "@example.test";
    registration.register("Test user", email, PASSWORD.toCharArray(), role);
    return email;
  }

  private MockHttpSession login(String email) throws Exception {
    return (MockHttpSession)
        mvc.perform(formLogin().user(email).password(PASSWORD))
            .andExpect(authenticated().withUsername(email))
            .andReturn()
            .getRequest()
            .getSession(false);
  }

  private long equipment() {
    String code = UUID.randomUUID().toString().substring(0, 20);
    jdbc.update(
        """
        insert into equipment (equipment_code,name,active,created_at,updated_at)
        values (?,'Test equipment',true,current_timestamp,current_timestamp)
        """,
        code);
    return jdbc.queryForObject(
        "select id from equipment where equipment_code = ?", Long.class, code);
  }

  private static String inspection(long equipment, long user) {
    return """
        {"equipmentId":%d,"userId":%d,"inspectionAt":"2026-11-30T12:00:00","comment":"test"}
        """
        .formatted(equipment, user);
  }
}
