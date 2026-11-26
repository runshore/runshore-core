package uk.co.runshore.sybase;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

/**
 * Main entry point for the RunShore SAP ASE demonstration application.
 */
@SpringBootApplication
public class SybaseCustomerOrdersApplication {

    public static void main(String[] args) {
        SpringApplication.run(SybaseCustomerOrdersApplication.class, args);
    }
}
