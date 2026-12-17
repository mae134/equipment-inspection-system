package com.mae134.equipmentinspection.user;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.verifyNoMoreInteractions;
import static org.mockito.Mockito.when;

import com.mae134.equipmentinspection.user.UserDeletionService.DeletionMode;
import com.mae134.equipmentinspection.user.UserDeletionService.DeletionTarget;
import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Stream;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.PessimisticLockingFailureException;
import tools.jackson.databind.json.JsonMapper;

class UserDeletionCommandTest {
  private static final String EXECUTION = "4cdf21bb-b717-4691-87df-1e990029852e";
  private static final String EMAIL = "Name@example.test";
  private static final DeletionTarget TARGET =
      new DeletionTarget(
          12,
          "Test\n\u001bUser",
          EMAIL,
          "INSPECTOR",
          true,
          LocalDateTime.parse("2026-12-01T12:00"),
          DeletionMode.PHYSICAL,
          false);
  private static final String INSPECT =
      """
      {"operation":"inspect","executionId":"%s","email":"%s"}
      """
          .formatted(EXECUTION, EMAIL)
          .strip();
  private static final String DELETE =
      """
      {"operation":"delete","executionId":"%s","confirmed":true,"target":{
      "id":12,"name":"Test\\n\\u001bUser","email":"%s","role":"INSPECTOR","active":true,
      "updatedAt":"2026-12-01T12:00","mode":"PHYSICAL","relatedInspections":false}}
      """
          .formatted(EXECUTION, EMAIL)
          .strip();

  private final UserDeletionService service = mock(UserDeletionService.class);
  private final ByteArrayOutputStream output = new ByteArrayOutputStream();
  private final UserDeletionCommand command =
      new UserDeletionCommand(service, new PrintStream(output, true, StandardCharsets.UTF_8));

  @BeforeEach
  void validateEmailAsInProduction() {
    when(service.validateEmail(EMAIL)).thenReturn(EMAIL);
  }

  @Test
  void awsPreviewContainsOnlyApprovedFieldsAndCorrelatesExecution() {
    when(service.inspect(EMAIL)).thenReturn(TARGET);

    assertThat(command.runAws(INSPECT)).isZero();
    var result = JsonMapper.shared().readTree(message());
    assertThat(result.size()).isEqualTo(3);
    assertThat(result.get("executionId").asString()).isEqualTo(EXECUTION);
    assertThat(result.get("operation").asString()).isEqualTo("inspect");
    var target = result.get("target");
    assertThat(target.size()).isEqualTo(8);
    assertThat(target.get("name").asString()).isEqualTo(TARGET.name());
    assertThat(target.get("email").asString()).isEqualTo(EMAIL);
    assertThat(target.get("id").longValue()).isEqualTo(TARGET.id());
    assertThat(target.get("role").asString()).isEqualTo(TARGET.role());
    assertThat(target.get("active").asBoolean()).isTrue();
    assertThat(target.get("updatedAt").asString()).isEqualTo(TARGET.updatedAt().toString());
    assertThat(target.get("mode").asString()).isEqualTo("PHYSICAL");
    assertThat(target.get("relatedInspections").asBoolean()).isFalse();
    assertThat(message().lines()).hasSize(1);
    assertThat(message()).doesNotContain("\u001b", "password", "hash");
    verify(service).inspect(EMAIL);
    verifyNoMoreInteractions(service);
  }

  @Test
  void awsDeleteRequiresConfirmationAndReturnsOutcomeWithoutPersonalInformation() {
    assertThat(command.runAws(DELETE.replace("confirmed\":true", "confirmed\":false")))
        .isEqualTo(3);
    verify(service).validateEmail(EMAIL);
    verifyNoMoreInteractions(service);

    when(service.delete(TARGET)).thenReturn(DeletionMode.PHYSICAL);
    output.reset();
    assertThat(command.runAws(DELETE)).isZero();
    verify(service).delete(TARGET);
    var result = JsonMapper.shared().readTree(message());
    assertThat(result.size()).isEqualTo(3);
    assertThat(result.get("operation").asString()).isEqualTo("delete");
    assertThat(result.get("executionId").asString()).isEqualTo(EXECUTION);
    assertThat(result.get("outcome").asString()).isEqualTo("PHYSICAL");
    assertThat(message()).doesNotContain(EMAIL, "Test", "target");
  }

  @ParameterizedTest
  @MethodSource("invalidPayloads")
  void awsRejectsInvalidPayloadWithoutEchoingIt(String payload) {
    assertThat(command.runAws(payload)).isEqualTo(2);
    assertThat(message().strip()).isEqualTo("Invalid deletion payload.");
    verifyNoInteractions(service);
  }

  static Stream<String> invalidPayloads() {
    return Stream.of(
        null,
        "",
        "null",
        "[]",
        INSPECT + " {}",
        INSPECT.replace("inspect", "other"),
        INSPECT.replace(EXECUTION, "invalid"),
        INSPECT.replace("\"email\":", "\"secret\":"),
        INSPECT.replace("\"" + EMAIL + "\"", "7"),
        INSPECT.replace("\"email\"", "\"executionId\""),
        INSPECT.replace("}", ",\"unexpected\":\"secret\"}"),
        INSPECT.replace(EMAIL, "é".repeat(2050)),
        DELETE.replace("\"confirmed\":true,", ""),
        DELETE.replace("\"confirmed\":true", "\"confirmed\":\"true\""),
        DELETE.replace("\"id\":12", "\"id\":12.0"),
        DELETE.replace("\"id\":12", "\"id\":12,\"id\":12"),
        DELETE.replace("\"id\":12", "\"id\":12,\"passwordHash\":\"secret\""),
        DELETE.replace("\"relatedInspections\":false", "\"other\":false"));
  }

  @Test
  void awsPayloadLimitIsInclusive() {
    when(service.inspect(EMAIL)).thenReturn(TARGET);
    assertThat(command.runAws(" ".repeat(4096 - INSPECT.length()) + INSPECT)).isZero();
    output.reset();
    assertThat(command.runAws(" ".repeat(4097 - INSPECT.length()) + INSPECT)).isEqualTo(2);
  }

  @Test
  void localRejectsNoninteractiveAndCancelsWithoutMutation() {
    assertThat(command.runLocal(null)).isEqualTo(1);
    assertThat(command.runLocal(prompt -> null)).isEqualTo(3);
    verifyNoInteractions(service);

    when(service.inspect(EMAIL)).thenReturn(TARGET);
    for (String answer : List.of("", "n", "yes")) {
      assertThat(command.runLocal(prompt -> prompt.startsWith("Email") ? EMAIL : answer))
          .isEqualTo(3);
    }
    assertThat(command.runLocal(prompt -> prompt.startsWith("Email") ? EMAIL : null)).isEqualTo(3);
    assertThat(message()).contains("Test??User").doesNotContain("Test\n", "\u001b");
    verify(service, org.mockito.Mockito.times(4)).inspect(EMAIL);
    verifyNoMoreInteractions(service);
  }

  @Test
  void localShowsTargetBeforeOfferingConfirmation() {
    when(service.inspect(EMAIL)).thenReturn(TARGET);
    when(service.delete(TARGET)).thenReturn(DeletionMode.PHYSICAL);
    var reads = new AtomicInteger();
    assertThat(
            command.runLocal(
                prompt -> {
                  if (reads.getAndIncrement() == 0) {
                    assertThat(prompt).isEqualTo("Email: ");
                    return EMAIL;
                  }
                  assertThat(message())
                      .contains("Environment: LOCAL", "User ID: 12", EMAIL, "PHYSICAL");
                  assertThat(prompt).isEqualTo("Delete this user? [y/N]: ");
                  return " Y ";
                }))
        .isZero();
    assertThat(reads).hasValue(2);
    assertThat(message()).contains("SUCCESS: User deleted.");
    verify(service).delete(TARGET);
  }

  @Test
  void awsReportsMissingStaleLockAndIntegrityErrorsWithoutSensitiveDetails() {
    when(service.inspect(EMAIL)).thenThrow(new UserDeletionService.TargetMissing());
    assertThat(command.runAws(INSPECT)).isEqualTo(1);
    assertThat(message().strip()).isEqualTo("Deletion target not found.");
    for (RuntimeException failure :
        List.of(
            new UserDeletionService.TargetChanged(),
            new PessimisticLockingFailureException("sensitive test sentinel"),
            new DataIntegrityViolationException("sensitive test sentinel"))) {
      output.reset();
      doThrow(failure).when(service).delete(TARGET);
      assertThat(command.runAws(DELETE)).isEqualTo(1);
      assertThat(message()).doesNotContain("sensitive test sentinel", EMAIL, "outcome");
    }
  }

  private String message() {
    return output.toString(StandardCharsets.UTF_8);
  }
}
