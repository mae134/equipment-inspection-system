package com.mae134.equipmentinspection;

import ch.qos.logback.classic.Level;
import ch.qos.logback.classic.LoggerContext;
import com.mae134.equipmentinspection.user.UserDeletionCommand;
import com.mae134.equipmentinspection.user.UserDeletionService;
import com.mae134.equipmentinspection.user.UserRegistrationCommand;
import com.mae134.equipmentinspection.user.UserRegistrationService;
import java.util.LinkedHashMap;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.WebApplicationType;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.event.ApplicationEnvironmentPreparedEvent;
import org.springframework.boot.context.logging.LoggingApplicationListener;
import org.springframework.boot.context.properties.bind.Bindable;
import org.springframework.boot.context.properties.bind.Binder;
import org.springframework.context.ApplicationListener;
import org.springframework.core.Ordered;
import org.springframework.core.env.MapPropertySource;
import org.springframework.core.env.Profiles;

@SpringBootApplication
public class EquipmentInspectionSystemApplication {

  private static final String REGISTRATION = "user-registration";
  private static final String DELETION = "user-deletion";
  private static final Map<String, String> DEDICATED_SETTINGS =
      Map.of(
          "spring.main.web-application-type", "none",
          "spring.sql.init.mode", "never",
          "spring.jpa.hibernate.ddl-auto", "none",
          "spring.jpa.show-sql", "false");

  public static void main(String[] args) {
    if (modeRequested(args, DELETION)) {
      System.exit(runDeletion(args));
      return;
    }
    if (!registrationRequested(args)) {
      SpringApplication application =
          new SpringApplication(EquipmentInspectionSystemApplication.class);
      application.addListeners(new DedicatedEnvironment(null));
      application.run(args);
      return;
    }
    System.exit(runRegistration(args));
  }

  static boolean registrationRequested(String[] args) {
    return modeRequested(args, REGISTRATION);
  }

  private static boolean modeRequested(String[] args, String mode) {
    String option = "--" + mode;
    for (String arg : args) {
      if (arg.equals(option) || arg.startsWith(option + "=")) {
        return true;
      }
    }
    return false;
  }

  static int runDeletion(String[] args) {
    if (args.length != 1
        || !("--user-deletion=local".equals(args[0]) || "--user-deletion=aws".equals(args[0]))) {
      System.err.println("Select exactly one deletion mode: local or aws.");
      return 2;
    }

    suppressStartupLogging();
    try (var context = deletionApplication().run()) {
      var command = new UserDeletionCommand(context.getBean(UserDeletionService.class), System.out);
      return "--user-deletion=local".equals(args[0])
          ? command.runLocal()
          : command.runAws(System.getenv("USER_DELETION_PAYLOAD"));
    } catch (InvalidDedicatedConfiguration ex) {
      System.err.println("Conflicting deletion startup configuration.");
      return 2;
    } catch (RuntimeException ex) {
      System.err.println("Deletion application failed.");
      return 1;
    }
  }

  static int runRegistration(String[] args) {
    if (args.length != 1
        || !("--user-registration=local".equals(args[0])
            || "--user-registration=aws".equals(args[0]))) {
      System.err.println("Select exactly one registration mode: local or aws.");
      return 2;
    }

    suppressStartupLogging();
    try (var context = registrationApplication().run()) {
      var command =
          new UserRegistrationCommand(context.getBean(UserRegistrationService.class), System.out);
      return "--user-registration=local".equals(args[0])
          ? command.runLocal()
          : command.runAws(System.getenv("USER_REGISTRATION_PAYLOAD"));
    } catch (InvalidDedicatedConfiguration ex) {
      System.err.println("Conflicting registration startup configuration.");
      return 2;
    } catch (RuntimeException ex) {
      System.err.println("Registration application failed.");
      return 1;
    }
  }

  private static void suppressStartupLogging() {
    // Spring Boot が専用ログ設定を読み込む前に、設定データの処理が失敗することがある。
    if (LoggerFactory.getILoggerFactory() instanceof LoggerContext loggers) {
      loggers.reset();
      loggers.getLogger(Logger.ROOT_LOGGER_NAME).setLevel(Level.OFF);
    }
  }

  static SpringApplication registrationApplication() {
    return dedicatedApplication(REGISTRATION);
  }

  static SpringApplication deletionApplication() {
    return dedicatedApplication(DELETION);
  }

  private static SpringApplication dedicatedApplication(String profile) {
    SpringApplication application =
        new SpringApplication(EquipmentInspectionSystemApplication.class);
    application.setWebApplicationType(WebApplicationType.NONE);
    application.setAdditionalProfiles(profile);
    application.addListeners(new DedicatedEnvironment(profile));
    return application;
  }

  private record DedicatedEnvironment(String profile)
      implements ApplicationListener<ApplicationEnvironmentPreparedEvent>, Ordered {

    @Override
    public int getOrder() {
      // 設定ファイルの解決後、ログとコンテキストの初期化前に検査する。
      return LoggingApplicationListener.DEFAULT_ORDER - 1;
    }

    @Override
    public void onApplicationEvent(ApplicationEnvironmentPreparedEvent event) {
      var environment = event.getEnvironment();
      for (String dedicatedProfile : new String[] {REGISTRATION, DELETION}) {
        if (!dedicatedProfile.equals(profile)
            && environment.acceptsProfiles(Profiles.of(dedicatedProfile))) {
          throw new InvalidDedicatedConfiguration(dedicatedProfile);
        }
      }
      if (profile == null) {
        return;
      }

      // Hibernate や JDBC のエラーには、パスワードハッシュなどのバインド値が含まれることがある。
      Map<String, Object> fixed = new LinkedHashMap<>();
      fixed.put("logging.config", "classpath:user-registration-logback.xml");
      fixed.put("debug", "false");
      fixed.put("trace", "false");
      fixed.put("spring.main.banner-mode", "off");
      fixed.put("spring.main.log-startup-info", "false");
      var propertySource = new MapPropertySource("dedicatedCliSafety", fixed);
      environment.getPropertySources().addFirst(propertySource);

      for (var entry : DEDICATED_SETTINGS.entrySet()) {
        if (!entry.getValue().equalsIgnoreCase(environment.getProperty(entry.getKey()))) {
          throw new InvalidDedicatedConfiguration(profile);
        }
      }

      Map<String, String> jpaProperties =
          Binder.get(environment)
              .bind("spring.jpa.properties", Bindable.mapOf(String.class, String.class))
              .orElse(Map.of());
      for (var entry : jpaProperties.entrySet()) {
        String key = entry.getKey();
        if (key.startsWith("hibernate.hbm2ddl.")
            || key.startsWith("jakarta.persistence.schema-generation.")
            || key.startsWith("javax.persistence.schema-generation.")
            || ("hibernate.show_sql".equals(key) && !"false".equalsIgnoreCase(entry.getValue()))) {
          throw new InvalidDedicatedConfiguration(profile);
        }
      }
      if (environment.containsProperty("spring.datasource.hikari.connection-init-sql")) {
        throw new InvalidDedicatedConfiguration(profile);
      }
      fixed.putAll(DEDICATED_SETTINGS);
      fixed.put("spring.jpa.properties.hibernate.show_sql", "false");
      fixed.put(
          "spring.jpa.properties.jakarta.persistence.schema-generation.database.action", "none");
      fixed.put(
          "spring.jpa.properties.jakarta.persistence.schema-generation.scripts.action", "none");
      for (String logger :
          Binder.get(environment)
              .bind("logging.level", Bindable.mapOf(String.class, String.class))
              .orElse(Map.of())
              .keySet()) {
        fixed.put("logging.level." + logger, "OFF");
      }
    }
  }

  private static final class InvalidDedicatedConfiguration extends IllegalArgumentException {
    private InvalidDedicatedConfiguration(String profile) {
      super(
          "Select "
              + (REGISTRATION.equals(profile) ? "registration" : "deletion")
              + " explicitly and use compatible startup settings.");
    }
  }
}
