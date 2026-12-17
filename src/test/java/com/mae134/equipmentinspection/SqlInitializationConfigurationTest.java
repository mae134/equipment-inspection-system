package com.mae134.equipmentinspection;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.boot.context.config.ConfigDataEnvironmentPostProcessor;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.mock.env.MockEnvironment;

class SqlInitializationConfigurationTest {

  @Test
  void h2SkipsPostgresBootstrapAndCannotBeUsedForExplicitLocalInitialization() throws Exception {
    var dataSource = new DriverManagerDataSource("jdbc:h2:mem:bootstrap", "sa", "");
    var configuration = new SqlInitializationConfiguration();
    var environment = loadConfiguration("dev");
    try (var bootstrap = configuration.databaseBootstrap(dataSource, environment)) {
      bootstrap.finish();
    }

    environment.setProperty("app.init.require-empty", "true");
    assertThatThrownBy(() -> configuration.databaseBootstrap(dataSource, environment))
        .isInstanceOf(IllegalStateException.class)
        .hasMessage("Local initialization requires PostgreSQL.");
  }

  @Test
  void normalAndDevelopmentProfilesHaveSeparateDefaults() {
    var normal = loadConfiguration();
    var development = loadConfiguration("dev");
    assertThat(normal.getProperty("app.seed.demo-data")).isEqualTo("false");
    assertThat(development.getProperty("app.seed.demo-data")).isEqualTo("true");
    assertThat(normal.getProperty("spring.sql.init.mode")).isEqualTo("never");
    assertThat(development.getProperty("spring.sql.init.mode")).isEqualTo("never");
    assertThat(normal.getProperty("spring.jpa.hibernate.ddl-auto")).isEqualTo("update");
  }

  @ParameterizedTest
  @CsvSource({"default,true", "default,false", "dev,true", "dev,false"})
  void sharedSettingOverridesEitherProfile(String profile, String value) {
    var environment = loadConfiguration(profile);
    environment.setProperty("APP_SEED_DEMO_DATA", value);
    assertThat(
            SqlInitializationConfiguration.parseDemoData(
                environment.getRequiredProperty("app.seed.demo-data")))
        .isEqualTo(Boolean.parseBoolean(value));
  }

  @ParameterizedTest
  @ValueSource(strings = {"", "yes", "TRUE", "false ", "unsupported"})
  void invalidSettingFailsWithoutDisplayingItsValue(String value) {
    assertThatThrownBy(() -> SqlInitializationConfiguration.parseDemoData(value))
        .isInstanceOf(IllegalArgumentException.class)
        .hasMessage("APP_SEED_DEMO_DATA must be true or false.");
  }

  private MockEnvironment loadConfiguration(String... activeProfiles) {
    // テストクラスパスの設定を除外して実行用の設定を読む。
    var mainResources =
        EquipmentInspectionSystemApplication.class
            .getProtectionDomain()
            .getCodeSource()
            .getLocation();
    var environment = new MockEnvironment();
    environment.setProperty("spring.config.location", mainResources.toExternalForm());
    environment.setActiveProfiles(activeProfiles);
    ConfigDataEnvironmentPostProcessor.applyTo(environment);
    return environment;
  }
}
