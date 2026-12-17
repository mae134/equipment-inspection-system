package com.mae134.equipmentinspection.user;

import com.mae134.equipmentinspection.user.UserDeletionService.DeletionMode;
import com.mae134.equipmentinspection.user.UserDeletionService.DeletionTarget;
import java.io.Console;
import java.io.PrintStream;
import java.nio.CharBuffer;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;
import java.util.Set;
import java.util.regex.Pattern;
import tools.jackson.core.StreamReadFeature;
import tools.jackson.core.json.JsonWriteFeature;
import tools.jackson.databind.DeserializationFeature;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

public class UserDeletionCommand {
  private static final JsonMapper JSON =
      JsonMapper.builder()
          .enable(StreamReadFeature.STRICT_DUPLICATE_DETECTION)
          .enable(DeserializationFeature.FAIL_ON_TRAILING_TOKENS)
          .enable(JsonWriteFeature.ESCAPE_NON_ASCII)
          .build();
  private static final Pattern EXECUTION_ID =
      Pattern.compile("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
  private static final Set<String> INSPECT = Set.of("operation", "executionId", "email");
  private static final Set<String> DELETE =
      Set.of("operation", "executionId", "confirmed", "target");
  private static final Set<String> TARGET =
      Set.of("id", "name", "email", "role", "active", "updatedAt", "mode", "relatedInspections");

  private final UserDeletionService service;
  private final PrintStream output;

  public UserDeletionCommand(UserDeletionService service, PrintStream output) {
    this.service = service;
    this.output = output;
  }

  public int runLocal() {
    Console console = System.console();
    return runLocal(console == null ? null : prompt -> console.readLine("%s", prompt));
  }

  int runLocal(Terminal terminal) {
    if (terminal == null) {
      output.println("Deletion requires an interactive console.");
      return 1;
    }
    try {
      output.println("Environment: LOCAL");
      String email = terminal.readLine("Email: ");
      if (email == null) {
        return cancelled();
      }
      DeletionTarget target = service.inspect(email);
      output.printf(
          "User ID: %d%nName: %s%nEmail: %s%nRole: %s%nActive: %s%nUpdated at: %s%n"
              + "Related inspections: %s%nDeletion type: %s%n",
          target.id(),
          display(target.name()),
          display(target.email()),
          display(target.role()),
          target.active(),
          target.updatedAt(),
          target.relatedInspections(),
          target.mode());
      output.println(
          switch (target.mode()) {
            case PHYSICAL -> "The user record will be removed.";
            case LOGICAL ->
                "The user will be disabled. Existing inspection records will be preserved.";
            case ALREADY_PROCESSED -> "The user is already disabled. No change is expected.";
          });
      String answer = terminal.readLine("Delete this user? [y/N]: ");
      if (answer == null || !"y".equalsIgnoreCase(answer.strip())) {
        return cancelled();
      }
      output.println(
          switch (service.delete(target)) {
            case PHYSICAL -> "SUCCESS: User deleted.";
            case LOGICAL -> "SUCCESS: User disabled.";
            case ALREADY_PROCESSED -> "SUCCESS: User already processed.";
          });
      return 0;
    } catch (RuntimeException ex) {
      return failure(ex);
    }
  }

  public int runAws(String payload) {
    JsonNode request;
    String executionId;
    String operation;
    DeletionTarget target;
    try {
      if (!fitsPayloadLimit(payload)) {
        return invalidPayload();
      }
      request = JSON.readTree(payload);
      operation = text(request, "operation");
      executionId = text(request, "executionId");
      if (!EXECUTION_ID.matcher(executionId).matches()) {
        return invalidPayload();
      }
      switch (operation) {
        case "inspect" -> {
          requireFields(request, INSPECT);
          text(request, "email");
          target = null;
        }
        case "delete" -> {
          requireFields(request, DELETE);
          boolean confirmed = bool(request, "confirmed");
          target = readTarget(request.get("target"));
          if (!confirmed) {
            return cancelled();
          }
        }
        default -> {
          return invalidPayload();
        }
      }
    } catch (RuntimeException ex) {
      return invalidPayload();
    }

    try {
      ObjectNode result = JSON.createObjectNode();
      result.put("operation", operation).put("executionId", executionId);
      if (target == null) {
        result.set("target", writeTarget(service.inspect(text(request, "email"))));
      } else {
        result.put("outcome", service.delete(target).name());
      }
      output.println(JSON.writeValueAsString(result));
      return 0;
    } catch (RuntimeException ex) {
      return failure(ex);
    }
  }

  private DeletionTarget readTarget(JsonNode target) {
    requireFields(target, TARGET);
    JsonNode id = target.path("id");
    String name = text(target, "name");
    String email = text(target, "email");
    String role = text(target, "role");
    boolean active = bool(target, "active");
    boolean related = bool(target, "relatedInspections");
    DeletionMode mode = DeletionMode.valueOf(text(target, "mode"));
    if (!id.isIntegralNumber()
        || !id.canConvertToLong()
        || id.longValue() < 1
        || name.codePointCount(0, name.length()) > 100
        || !email.equals(service.validateEmail(email))
        || !UserDeletionService.supportedRole(role)
        || (mode == DeletionMode.PHYSICAL && related)
        || (mode == DeletionMode.LOGICAL && (!related || !active))
        || (mode == DeletionMode.ALREADY_PROCESSED && (!related || active))) {
      throw new IllegalArgumentException();
    }
    return new DeletionTarget(
        id.longValue(),
        name,
        email,
        role,
        active,
        LocalDateTime.parse(text(target, "updatedAt")),
        mode,
        related);
  }

  private static ObjectNode writeTarget(DeletionTarget target) {
    return JSON.createObjectNode()
        .put("id", target.id())
        .put("name", target.name())
        .put("email", target.email())
        .put("role", target.role())
        .put("active", target.active())
        .put("updatedAt", target.updatedAt().toString())
        .put("mode", target.mode().name())
        .put("relatedInspections", target.relatedInspections());
  }

  private static boolean fitsPayloadLimit(String payload) {
    if (payload == null || payload.length() > 4096) {
      return false;
    }
    return StandardCharsets.UTF_8.newEncoder().canEncode(CharBuffer.wrap(payload))
        && payload.getBytes(StandardCharsets.UTF_8).length <= 4096;
  }

  private static void requireFields(JsonNode node, Set<String> fields) {
    if (!node.isObject() || node.size() != fields.size() || !fields.stream().allMatch(node::has)) {
      throw new IllegalArgumentException();
    }
  }

  private static String text(JsonNode node, String field) {
    JsonNode value = node.path(field);
    if (!value.isString()) {
      throw new IllegalArgumentException();
    }
    String text = value.asString();
    if (!StandardCharsets.UTF_8.newEncoder().canEncode(text)) {
      throw new IllegalArgumentException();
    }
    return text;
  }

  private static boolean bool(JsonNode node, String field) {
    JsonNode value = node.path(field);
    if (!value.isBoolean()) {
      throw new IllegalArgumentException();
    }
    return value.asBoolean();
  }

  private static String display(String value) {
    return value.replaceAll("[\\p{C}\\p{Zl}\\p{Zp}]", "?");
  }

  private int failure(RuntimeException ex) {
    if (ex instanceof UserDeletionService.InvalidInput) {
      output.println("Invalid email address or unsupported role.");
      return 2;
    }
    if (ex instanceof UserDeletionService.TargetMissing) {
      output.println("Deletion target not found.");
    } else if (ex instanceof UserDeletionService.TargetChanged) {
      output.println("Deletion target changed. Inspect and confirm again.");
    } else {
      output.println("Deletion failed.");
    }
    return 1;
  }

  private int invalidPayload() {
    output.println("Invalid deletion payload.");
    return 2;
  }

  private int cancelled() {
    output.println("Deletion cancelled.");
    return 3;
  }

  @FunctionalInterface
  interface Terminal {
    String readLine(String prompt);
  }
}
