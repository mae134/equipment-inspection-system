package com.mae134.equipmentinspection;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.mae134.equipmentinspection.security.SecurityConfig;
import com.mae134.equipmentinspection.user.UserDeletionService;
import java.sql.DriverManager;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.boot.web.server.context.WebServerApplicationContext;

class UserDeletionStartupTest {
  private static final String DATABASE = "jdbc:h2:mem:deletion-startup";
  private static final String DATASOURCE = "--spring.datasource.url=" + DATABASE;

  @ParameterizedTest
  @ValueSource(strings = {"", "dev"})
  void deletionDisablesWebAndDatabaseInitialization(String profile) throws Exception {
    try (var connection = DriverManager.getConnection(DATABASE, "sa", "");
        var context =
            EquipmentInspectionSystemApplication.deletionApplication()
                .run(
                    DATASOURCE,
                    "--spring.profiles.active=" + profile,
                    "--spring.sql.init.schema-locations=classpath:missing-test-schema.sql",
                    "--logging.config=classpath:nonexistent-log-config.xml",
                    "--logging.level.org.hibernate.orm.jdbc.bind=TRACE",
                    "--debug")) {
      assertThat(context).isNotInstanceOf(WebServerApplicationContext.class);
      assertThat(context.getBeansOfType(SecurityConfig.class)).isEmpty();
      assertThat(context.getBean(UserDeletionService.class)).isNotNull();
      assertThat(context.getEnvironment().getProperty("logging.config"))
          .isEqualTo("classpath:user-registration-logback.xml");
      assertThat(context.getEnvironment().getProperty("logging.level.org.hibernate.orm.jdbc.bind"))
          .isEqualTo("OFF");
      assertThat(context.getEnvironment().getProperty("debug")).isEqualTo("false");
      try (var tables = connection.getMetaData().getTables(null, "PUBLIC", "%", null)) {
        assertThat(tables.next()).isFalse();
      }
    }
  }

  @ParameterizedTest
  @ValueSource(
      strings = {
        "--spring.main.web-application-type=servlet",
        "--spring.sql.init.mode=always",
        "--spring.jpa.hibernate.ddl-auto=update",
        "--spring.jpa.show-sql=true",
        "--spring.jpa.properties[hibernate.show_sql]=true",
        "--spring.jpa.properties[hibernate.hbm2ddl.auto]=create",
        "--spring.jpa.properties[jakarta.persistence.schema-generation.database.action]=drop-and-create",
        "--spring.datasource.hikari.connection-init-sql=CREATE TABLE unexpected (id INT)",
        "--spring.profiles.active=user-registration"
      })
  void rejectsUnsafeEffectiveConfiguration(String setting) {
    assertThatThrownBy(
            () ->
                EquipmentInspectionSystemApplication.deletionApplication().run(DATASOURCE, setting))
        .isInstanceOf(IllegalArgumentException.class);
  }

  @Test
  void rejectsStandaloneDeletionProfileAndConflictingDedicatedModes() {
    assertThatThrownBy(
            () ->
                EquipmentInspectionSystemApplication.main(
                    new String[] {DATASOURCE, "--spring.profiles.active=user-deletion"}))
        .isInstanceOf(IllegalArgumentException.class)
        .hasMessage("Select deletion explicitly and use compatible startup settings.");
    assertThatThrownBy(
            () ->
                EquipmentInspectionSystemApplication.registrationApplication()
                    .run(DATASOURCE, "--spring.profiles.active=user-deletion"))
        .isInstanceOf(IllegalArgumentException.class);
    assertThat(
            EquipmentInspectionSystemApplication.runDeletion(
                new String[] {"--user-deletion=aws", "--user-registration=local"}))
        .isEqualTo(2);
    assertThat(
            EquipmentInspectionSystemApplication.runDeletion(
                new String[] {"--user-deletion=local", "--user-deletion=aws"}))
        .isEqualTo(2);
    assertThat(
            EquipmentInspectionSystemApplication.runDeletion(
                new String[] {"--user-deletion=other"}))
        .isEqualTo(2);
    assertThat(EquipmentInspectionSystemApplication.runDeletion(new String[] {"--user-deletion"}))
        .isEqualTo(2);
    assertThat(
            EquipmentInspectionSystemApplication.runDeletion(
                new String[] {"--user-deletion=local", DATASOURCE}))
        .isEqualTo(2);
  }
}
