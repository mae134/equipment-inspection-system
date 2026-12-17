FROM eclipse-temurin:21-jdk AS build

WORKDIR /build
COPY .mvn/ .mvn/
COPY mvnw pom.xml ./
COPY src/ src/
RUN chmod +x mvnw && ./mvnw -B -DskipTests package

FROM eclipse-temurin:21-jre AS runtime-base

WORKDIR /app
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]

FROM runtime-base AS compose-local

COPY --from=build /build/target/equipment-inspection-system-0.0.1-SNAPSHOT.jar app.jar

FROM runtime-base AS runtime

COPY target/equipment-inspection-system-0.0.1-SNAPSHOT.jar app.jar
